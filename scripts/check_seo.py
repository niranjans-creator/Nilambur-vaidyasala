"""Validate static SEO contracts without network access or third-party packages."""
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit
import json
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent
ORIGIN = "https://www.nilamburvaidyasala.com"
PUBLIC = {
    "index",
    "about",
    "products",
    "online-consultation",
    "privacy",
    "doctor-adarsh",
    "doctor-ameen",
    "doctor-ramya",
    "doctor-raniya",
    "doctor-salim",
    "doctor-sheji",
    "doctor-sripriya",
}


class Page(HTMLParser):
    def __init__(self, source):
        super().__init__()
        self.meta, self.links, self.ids, self.hrefs, self.scripts = {}, [], set(), [], []
        self.h1s = 0
        self.script = None
        self.feed(source)

    def handle_starttag(self, tag, attrs):
        data = dict(attrs)
        if "id" in data:
            assert data["id"] not in self.ids, "Duplicate element ID: " + data["id"]
            self.ids.add(data["id"])
        if tag == "h1":
            self.h1s += 1
        if tag == "meta":
            key = data.get("name", data.get("property"))
            if key:
                assert key not in self.meta, "Duplicate meta tag: " + key
                self.meta[key] = data.get("content", "")
        if tag == "link":
            self.links.append(data)
        if tag == "a" and data.get("href"):
            self.hrefs.append(data["href"])
        if tag == "script":
            self.script = [data, ""]

    def handle_data(self, data):
        if self.script is not None:
            self.script[1] += data

    def handle_endtag(self, tag):
        if tag == "script" and self.script is not None:
            self.scripts.append(self.script)
            self.script = None


pages = {p.stem: Page(p.read_text()) for p in ROOT.glob("*.html")}
sitemap = ET.parse(ROOT / "sitemap.xml")
locations = [node.text for node in sitemap.findall(".//{*}loc")]
assert len(locations) == len(set(locations)), "Duplicate sitemap URL"
assert len(locations) == len(PUBLIC), "Unexpected sitemap page count"
titles, descriptions, canonicals = set(), set(), set()

for name, page in pages.items():
    source = (ROOT / (name + ".html")).read_text()
    if name in PUBLIC:
        title = re.search(r"<title>(.*?)</title>", source, re.S)[1]
        assert title not in titles, "Duplicate page title"
        titles.add(title)
        assert page.h1s == 1, name + ": expected one main heading"
        description = page.meta.get("description", "")
        assert 70 <= len(description) <= 180, name + ": missing or unsuitable description"
        assert description not in descriptions, "Duplicate description"
        descriptions.add(description)
        canonical = [x["href"] for x in page.links if x.get("rel") == "canonical"]
        assert len(canonical) == 1, name + ": expected one canonical"
        expected = ORIGIN + ("/" if name == "index" else "/" + name)
        assert canonical[0] == expected, name + ": unexpected canonical URL"
        assert page.meta["og:url"] == expected
        assert page.meta["og:title"] == title
        assert page.meta["og:description"] == description
        assert page.meta["twitter:card"] == "summary"
        image = urlsplit(page.meta["og:image"])
        assert image.netloc == urlsplit(ORIGIN).netloc
        assert (ROOT / image.path.lstrip("/")).is_file(), "Missing social image"
        assert "noindex" not in page.meta["robots"]
        canonicals.add(expected)
        assert "[PLACEHOLDER]" not in source and "[PHONE NUMBER]" not in source
    else:
        assert "noindex" in page.meta.get("robots", ""), name + ": non-public page should be noindex"

    graphs = []
    for attrs, code in page.scripts:
        if attrs.get("type") == "application/ld+json":
            graph = json.loads(code)
            assert graph["@context"] == "https://schema.org"
            graphs.extend(graph["@graph"])
        elif code.strip():
            with tempfile.NamedTemporaryFile(suffix=".mjs", mode="w") as script:
                script.write(code)
                script.flush()
                result = subprocess.run(["node", "--check", script.name], capture_output=True, text=True)
                assert result.returncode == 0, name + ": " + result.stderr
    if name in PUBLIC:
        assert graphs, name + ": missing structured data"
    if name == "index":
        clinic = next(node for node in graphs if node["@type"] == "MedicalClinic")
        assert clinic["telephone"] == "+919446549329"
        assert clinic["address"]["streetAddress"] == "Palace Road"
        assert clinic["address"]["postalCode"] == "679329"
        assert "Palace Road, Nilambur, Kerala 679329" in source
        assert len(clinic["openingHoursSpecification"]) == 2
        topics = (
            "ayurvedic hospital in nilambur",
            "dhara",
            "kizhi",
            "massage",
            "kalari",
            "marma",
            "pregnancy",
            "maternity",
            "knee pain",
            "joint pain",
            "back pain",
        )
        assert all(topic in source.lower() for topic in topics), "Homepage is missing a target search topic"
    if name in PUBLIC - {"index"}:
        breadcrumb = next(node for node in graphs if node["@type"] == "BreadcrumbList")
        assert breadcrumb["itemListElement"][-1]["item"] == expected

    for href in page.hrefs:
        target = urlsplit(href)
        if target.scheme or target.netloc:
            continue
        path = unquote(target.path)
        if not path:
            destination = name
        elif path == "/":
            destination = "index"
        elif path.endswith(".html"):
            destination = Path(path).stem
        elif not Path(path).suffix:
            destination = path.strip("/")
        else:
            assert (ROOT / path.lstrip("/")).is_file(), name + ": broken file link " + href
            continue
        assert destination in pages, name + ": broken page link " + href
        if target.fragment:
            assert unquote(target.fragment) in pages[destination].ids, name + ": broken anchor " + href
    print(name + ": metadata, structured data, local links and script syntax passed")

assert canonicals == set(locations), "Sitemap and indexable canonicals differ"
robots = (ROOT / "robots.txt").read_text()
assert "Sitemap: " + ORIGIN + "/sitemap.xml" in robots
assert not re.search(r"Disallow:\s*/(?:admin|consult)(?:\s|/|$)", robots)
static_assets = (ROOT / "src/static-assets.mjs").read_text()
allowlisted = set(re.findall(r"^\s*'([^']+)',\s*$", static_assets, re.M))
required_assets = {f"{name}.html" for name in PUBLIC} | {"robots.txt", "sitemap.xml"}
assert required_assets <= allowlisted, "SEO pages or discovery files are missing from the Cloudflare asset allowlist"
result = subprocess.run(["node", "--check", str(ROOT / "assets/navigation.js")], capture_output=True, text=True)
assert result.returncode == 0, result.stderr
print("PASS: sitemap, canonical URLs, indexing controls and Cloudflare asset allowlist agree")
