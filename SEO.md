# SEO implementation

The production canonical origin is `https://www.nilamburvaidyasala.com`. Canonicals and the sitemap use extensionless URLs resolved by the Cloudflare Worker static path map. Existing `.html` links remain usable, and `/index` redirects to `/`.

## Included

- Unique titles, descriptions, canonical links, social metadata and favicon on public pages.
- Homepage `MedicalClinic` and `WebSite` JSON-LD; public page and breadcrumb data; video consultation `Service` data. The clinic's address is Palace Road, Nilambur, Kerala 679329, India, confirmed by the owner in this session.
- `robots.txt` and a sitemap of the five public information pages plus all seven doctor profiles; both files are in the Cloudflare static asset allowlist.
- Staff sign-in, the consultation booking/payment wizard, offline/reset utilities, and the generic client-rendered product-detail template have `noindex` directives. These pages remain crawlable so crawlers can read those directives; only API routes are disallowed in robots. These rules are indexing controls, not access controls.
- The Worker adds `X-Robots-Tag: noindex, nofollow` to every staging static response. Production public pages remain indexable; admin and booking utilities retain their route-specific noindex directives.
- Clearer homepage identity, one main H1 per public page, static store/consultation introductions, and linked clinic contact details in place of About page placeholders.
- Hospital opening hours and clinic appointment schedules retain their separate meanings. The Sunday hospital opening is specifically for the spine clinic.
- Clinic visit offer and video booking are labeled separately. No product prices, stock, ratings, professional credentials or treatment outcomes have been invented for structured data.
- Lazy loading for the below-the-fold spine illustration, image dimensions where known, and font connection hints.

## Validation

Run `python3 scripts/check_seo.py`. It checks metadata uniqueness, canonical/sitemap agreement, JSON-LD, indexing rules, local links and fragments, contact consistency, and script syntax without making network requests or submitting appointments.

## Search topics

The homepage targets the clinic's identity and location: Nilambur Vaidyasala and Ayurvedic hospital in Nilambur, Kerala. Visible sections describe the confirmed Ayurvedic services and therapies, including Dhara/Shirodhara, Kizhi, Abhyanga massage, Kalari, Marma and Panchakarma, and consultations for pregnancy and maternity care, knee and joint pain, and back pain. They direct visitors to book a consultation rather than promising outcomes; doctors assess suitability. Individual doctor profiles are canonical, included in the sitemap and linked from the homepage. The About page covers the institution's Ayurveda heritage; the online consultation page covers video consultations; the store covers Ayurvedic products.

Useful search queries to monitor after launch include “Ayurvedic hospital Nilambur”, “Ayurvedic treatment Nilambur”, “Dhara Nilambur”, “Kizhi Nilambur”, “Ayurvedic massage Nilambur”, “Kalari Nilambur”, “Marma Nilambur”, “pregnancy and maternity care Nilambur”, “knee pain Nilambur”, “joint pain Nilambur” and “back pain Nilambur”. These are search targets, not measured rankings or promises of visibility. The target topics appear in visitor-facing content rather than hidden keyword lists.

Google does not use the keywords meta tag for ranking. No hidden keyword blocks, duplicate location pages or unrelated keyword strings were added. Search results for broad terms such as “Hospital” and “Ayurveda” depend on the searcher's intent and location as well as competing sites. See [Google's SEO Starter Guide](https://developers.google.com/search/docs/fundamentals/seo-starter-guide) and [local ranking guidance](https://support.google.com/business/answer/7091).

## After deployment

1. After an approved Cloudflare deployment, verify that `https://www.nilamburvaidyasala.com` serves this version and that other domain variants resolve to the canonical host.
2. Verify the domain in Google Search Console with a property-specific verification record. No account verification token is available in the project, so none was fabricated or added.
3. Submit `https://www.nilamburvaidyasala.com/sitemap.xml` in Search Console, inspect the main public pages and doctor profiles, and request indexing.
4. Test the homepage in Google's Rich Results Test and inspect the deployed production and staging robots/noindex response headers. Validate `/index` redirects to `/` and `.html` URLs resolve to their clean equivalents while preserving query parameters and fragments.
5. Keep the clinic's name, address, phone and hours consistent with its owner-managed Google Business Profile. Update local listing information through that account when available.
6. Review Search Console indexing and Core Web Vitals after enough real traffic is collected. Local source checks are not a Lighthouse performance score or a guarantee of rankings.
7. In Search Console's Performance report, monitor impressions, clicks and query terms for the topics above. Use that evidence to guide later content improvements; do not infer visibility from the presence of keywords alone.

For future product search visibility, give each real product a stable detail URL with server-rendered name, description, image, current price and availability before adding `Product`/`Offer` data. The current carousel is a catalogue page; its initial HTML does not contain individual live products.

References: [Google SEO Starter Guide](https://developers.google.com/search/docs/fundamentals/seo-starter-guide), [Local business structured data](https://developers.google.com/search/docs/appearance/structured-data/local-business), [Sitemaps](https://developers.google.com/search/docs/crawling-indexing/sitemaps/build-sitemap), [Noindex directives](https://developers.google.com/search/docs/crawling-indexing/block-indexing).
