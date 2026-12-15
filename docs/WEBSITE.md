# TextWarden website

The landing page lives in `docs/index.html`. GitHub Pages can serve the `docs` directory directly. It includes the screenshot gallery, fonts, styles, and JavaScript. The existing Mac download badge links to the latest GitHub release. Updating the release requires no website edits.

## Preview locally

From the repository root, run `python3 -m http.server 8000 --bind 127.0.0.1 --directory docs` and open [the local preview](http://127.0.0.1:8000). Check the hero and each feature at desktop and mobile widths in both macOS appearances. Cycle through the gallery with the side arrows, swipes and keyboard. Verify wraparound, Home, End and reduced motion. Compare the pictured control or edit with the heading, caption and alt text. In AI Compose, switch from Instructions to Review draft and check both images. The outer arrows change features. Check that hovering over a screenshot or focusing the controls reveals the side arrows. Move the pointer away to check that they fade out. On touchscreens the arrows stay visible. Enlarge a screenshot and navigate with the chevrons, left and right keys, or a swipe. Check both AI Compose views and wraparound. Check that the full image fits in the viewer, then press Escape and verify the gallery shows the last image you viewed. Standalone screenshots have no arrows. In Writing Providers, check Local writing, Providers and Cloud spending. Check that the Apple Intelligence FAQ links to the provider section. Follow Privacy, FAQ and Getting started from the header and verify that the last link reaches the download button. Under Customize TextWarden, expand the toolbar and suggestion menus and switch between the two pill positions in Chrome. Disable JavaScript to read the feature tabs in sequence and use the native customization controls.

Use the original interface captures on the website. The HTML frame supplies the branding, caption, and warm backdrop. The README and screenshot gallery use their own branded artwork.

## Search and AI discovery

The homepage has separate sections for [privacy](index.html#privacy), [common questions](index.html#faq) and [getting started](index.html#download). Provider setup lives with the [Settings screenshots](index.html#writing-providers). The old /get-started/ path only redirects bookmarks and links in published release notes. Keep provider setup steps in the [provider guide](WRITING_PROVIDERS.md). When adding a public page, give it a descriptive title and description, an HTTPS canonical URL on `textwarden.io`, and a link from an existing page. Add its canonical URL to [sitemap.xml](sitemap.xml). The [crawler policy](robots.txt) advertises the sitemap and permits crawling of public content.

Keep the homepage’s `SoftwareApplication` data in sync with the visible product details. The homepage uses a JPEG of the Apple Mail example for link previews. The [AI reading guide](llms.txt) points tools to the official pages and the Markdown sources for detailed answers.

After publishing, check that the homepage, the sitemap, the crawler policy and the AI guide return HTTP 200 at the custom domain. Submit `https://textwarden.io/sitemap.xml` in the verified site properties, then inspect the homepage for indexing. Check that the old setup links open the corresponding homepage sections. Use the property reports to see which searches bring readers to the site. [Google Search Console](https://search.google.com/search-console) · [Bing Webmaster Tools](https://www.bing.com/webmasters/)

## Update Settings screenshots

Capture the installed Settings window using the same size for Light and Dark. In **Appearance**, change **Settings theme** and keep **Overlay theme** fixed. Restore the original Settings theme and grammar engine after capturing.

- The README and [screenshot gallery](SCREENSHOTS.md#general-settings) share the General images in `docs/screenshots/`. Check the desktop, narrow-screen and full-size links in each theme.
- The gallery and [LanguageTool setup guide](../CONFIGURATION.md#set-up-languagetool-on-macos) share the expanded server instructions. Run `make help-book` to bundle both sets of illustrations for offline Help.
- The Grammar categories tab shows Core Checks, and the Grammar engine tab shows the local LanguageTool setup. The customization panels show language preferences and appearance. Open each preview to check its full-size image and compare the caption with the visible selection.

## Publish on the two domains

1. Verify ownership of `textwarden.io` in the GitHub account’s Pages settings using the provided TXT record. Select **Deploy from a branch → main → /docs** under **Settings → Pages** in this repository. Confirm the custom domain is `textwarden.io`, matching `docs/CNAME`. [GitHub domain verification](https://docs.github.com/en/pages/configuring-a-custom-domain-for-your-github-pages-site/verifying-your-custom-domain-for-github-pages)
2. In the Cloudflare zone for `textwarden.io`, configure the apex (`@`) with four **DNS only** A records, one each for `185.199.108.153`, `185.199.109.153`, `185.199.110.153`, and `185.199.111.153`. Check for conflicting apex address records. Once GitHub verifies DNS and provisions the certificate, enable **Enforce HTTPS** in Pages settings. [GitHub apex domain setup](https://docs.github.com/en/pages/configuring-a-custom-domain-for-your-github-pages-site/managing-a-custom-domain-for-your-github-pages-site)
3. GitHub Pages supports one apex domain per site. In the Cloudflare zone for `textwarden.app`, create a **Proxied** A record for `@` pointing to `192.0.2.1` and confirm the edge certificate is active. Create a **Single Redirect** matching `http.host eq "textwarden.app"`. Use the dynamic destination `concat("https://textwarden.io", http.request.uri.path)`, status **301**, and enable **Preserve query string**. [Cloudflare domain redirects](https://developers.cloudflare.com/fundamentals/manage-domains/redirect-domain/)
4. Verify `curl -I https://textwarden.io/` returns 200 and `curl -I 'https://textwarden.app/?ref=local'` returns 301 with `Location: https://textwarden.io/?ref=local`. Check that the Mac download button opens the latest GitHub release.

To serve visitors who type `www.textwarden.io`, add a DNS-only `www` CNAME pointing to `philipschmid.github.io` in the `textwarden.io` zone. With the apex configured as the Pages custom domain, GitHub redirects the www host to it. After DNS and certificate provisioning, check `https://www.textwarden.io/` redirects to `https://textwarden.io/`. [GitHub Pages subdomain configuration](https://docs.github.com/en/pages/configuring-a-custom-domain-for-your-github-pages-site/managing-a-custom-domain-for-your-github-pages-site#configuring-a-subdomain)
