# SEO implementation

The configured canonical origin is `https://nilamburvaidyasala.com`, matching the clinic domain already documented in this project. Canonicals and the sitemap use Vercel's extensionless URLs (`cleanUrls: true`). Existing `.html` links remain usable in a static local preview and are normalized by Vercel. `/index` permanently redirects to `/`.

## Included

- Unique titles, descriptions, canonical links, social metadata and favicon on public pages.
- Homepage `MedicalClinic` and `WebSite` JSON-LD; public page and breadcrumb data; video consultation `Service` data. The clinic's address is Palace Road, Nilambur, Kerala 679329, India, confirmed by the owner in this session.
- `robots.txt` and a five-URL `sitemap.xml`: home, about, store, online consultation information and privacy notice.
- Staff sign-in and the consultation booking/payment wizard have `noindex` directives. They are deliberately crawlable so crawlers can read those directives; only API routes are disallowed in robots. These rules are indexing controls, not access controls.
- Clearer homepage identity, one main H1 per public page, static store/consultation introductions, and linked clinic contact details in place of About page placeholders.
- Hospital opening hours and clinic appointment schedules retain their separate meanings. The Sunday hospital opening is specifically for the spine clinic.
- Clinic visit offer and video booking are labeled separately. No product prices, stock, ratings, professional credentials or treatment outcomes have been invented for structured data.
- Lazy loading for the below-the-fold spine illustration, image dimensions where known, and font connection hints.

## Validation

Run `python3 scripts/check_seo.py`. It checks metadata uniqueness, canonical/sitemap agreement, JSON-LD, indexing rules, local links and fragments, contact consistency, and script syntax without making network requests or submitting appointments.

## Search topics

The homepage targets the clinic's identity and location: Nilambur Vaidyasala and Ayurvedic hospital in Nilambur. A visible care overview explains Ayurvedic healthcare, wellness and chikilsa (treatment), with links to the real departments, doctor schedules, therapies and booking options. The About page covers the institution's Ayurveda heritage; the online consultation page covers video consultations; the store covers Ayurvedic products.

Useful search queries to monitor after launch include “Vaidyasala Nilambur”, “Ayurveda hospital Nilambur”, “Ayurvedic healthcare Nilambur”, “Ayurvedic wellness Nilambur” and “Ayurvedic chikilsa Nilambur”. These are search targets, not measured rankings or promises of visibility. The requested broad words also appear naturally in visitor-facing content, rather than being repeated as keyword lists.

Google does not use the keywords meta tag for ranking. No hidden keyword blocks, duplicate location pages or unrelated keyword strings were added. Search results for broad terms such as “Hospital” and “Ayurveda” depend on the searcher's intent and location as well as competing sites. See [Google's SEO Starter Guide](https://developers.google.com/search/docs/fundamentals/seo-starter-guide) and [local ranking guidance](https://support.google.com/business/answer/7091).

## After deployment

1. Verify that the canonical HTTPS domain serves this version of the site and select it as the primary domain in Vercel. Redirect any other domain variants to it. The live domain could not be fetched by the browsing tool during implementation.
2. Verify the domain in Google Search Console with a property-specific verification record. No account verification token is available in the project, so none was fabricated or added.
3. Submit `https://nilamburvaidyasala.com/sitemap.xml` in Search Console, inspect the four main public landing pages, and request indexing.
4. Test the homepage in Google's Rich Results Test and inspect the deployed robots/noindex response headers. Validate `/index` redirects to `/` and `.html` URLs resolve to their clean equivalents while preserving query parameters and fragments.
5. Keep the clinic's name, address, phone and hours consistent with its owner-managed Google Business Profile. Update local listing information through that account when available.
6. Review Search Console indexing and Core Web Vitals after enough real traffic is collected. Local source checks are not a Lighthouse performance score or a guarantee of rankings.
7. In Search Console's Performance report, monitor impressions, clicks and query terms for the topics above. Use that evidence to guide later content improvements; do not infer visibility from the presence of keywords alone.

For future product search visibility, give each real product a stable detail URL with server-rendered name, description, image, current price and availability before adding `Product`/`Offer` data. The current carousel is a catalogue page; its initial HTML does not contain individual live products.

References: [Google SEO Starter Guide](https://developers.google.com/search/docs/fundamentals/seo-starter-guide), [Local business structured data](https://developers.google.com/search/docs/appearance/structured-data/local-business), [Sitemaps](https://developers.google.com/search/docs/crawling-indexing/sitemaps/build-sitemap), [Noindex directives](https://developers.google.com/search/docs/crawling-indexing/block-indexing).
