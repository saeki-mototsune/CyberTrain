# site/

The CyberTrain homepage (`index.html`), the deploy page (`deploy.html`: how an
app runs in production, Kamal or systemd behind Caddy, and on AWS Fargate or
Google Cloud) and the playground page
(`playground.html`, the way into the GitHub Codespaces playground) are written
by hand: static HTML and CSS with no build step, no framework and, as
committed, no third-party requests (the deploy adds one, the [analytics
tag](#analytics)). The getting-started tutorial (`tutorial.html`) and the
guides (`guide/`) are generated from Markdown (see [Generated
pages](#generated-pages)) into the same page shell. `assets/site.js` only adds
copy buttons, turns the home page's code panels into file tabs, marks the
current step in the contents lists and closes the language menu; every page
works with JavaScript off (the panels are then shown one after another). Each
page is also
translated into four languages (see [Translations](#translations)).

- `assets/brand/` — the logo files and [BRAND.md](assets/brand/BRAND.md)
  (construction system, colour tokens, clear space, which file to use where).
- `assets/fonts/` — Archivo and JetBrains Mono, latin subsets, self-hosted
  under the SIL Open Font License (`OFL-*.txt`).
- `assets/og/<lang>/<page>.png` — the social cards (`og:image`, 1200 x 630)
  of the home page, the tutorial, the playground page and the deploy page in
  each language, rendered by `script/og-cards` (see below); a guide page
  carries the home page's card.

`api/` is not in the repository: it is the API reference, which
`script/api-docs` builds with YARD (see the comment at its top) and the
Pages workflow builds before each deploy. The header and footer link to it.

## Two versions

The published site holds two versions, both built by `script/site-build`:

- `https://www.cybertrain.dev/`: the **latest release**, every page as the
  release's tag has it, built by the tag's own scripts;
- `https://www.cybertrain.dev/next/`: the **development version**, every page
  as `main` has it. Each page says so and links to the released one. It is
  left out of search results (`noindex`) and of the sitemap.

So a feature's documentation is merged with the feature and shows under
`next/` until the release. Nothing has to be held back or marked. A page that
only `next/` has is redirected to from its released address. The release
workflow starts the Pages workflow, which moves the top to the new release.

A change that the released site should show at once (a wrong statement, a part
that belongs to no version, such as the founder section) is merged to `main`
as usual, and its commit is listed in `script/site-build.d/backports`, in the
same pull request (the commit before) or a later one. It must be true of the
latest release. The Gate checks that the listed commits still apply to that
release. Scripts and the page shell are not backported: they come with the
next release. `script/contributors`, `script/analytics-tag` and the version
notices (`script/site-build.d/lib/versions.rb`) are `main`'s for both.

## Generated pages

`tutorial.html`, `<lang>/tutorial.html`, `guide/<name>.html` and
`<lang>/guide/<name>.html` are not in the repository either (they are in
`.gitignore`): `script/guide-pages` builds them from the Markdown in
[docs/guide/](../docs/guide) (`docs/guide/<lang>/` for the translations) and
the Pages workflow runs it before each deploy. Edit the Markdown, never the
HTML. The script also writes the old `api/file.<name>.html` URLs as redirects
into `api/`. The header and footer link to the guides' index,
`guide/index.html`. [docs/guide/README.md](../docs/guide/README.md) has the
conventions: front matter, the markers the Markdown uses for the page's
components, and the translation procedure.

Preview locally. `script/guide-pages` needs the kramdown, kramdown-parser-gfm
and rouge gems, `script/api-docs` yard, kramdown and kramdown-parser-gfm; the
workflows pin kramdown `~> 2.5`, kramdown-parser-gfm `~> 1.1` and rouge
`~> 5.1` (the install commands are in
[docs/guide/README.md](../docs/guide/README.md#building-and-previewing)):

```sh
script/api-docs                       # optional: builds site/api/
script/guide-pages                    # builds the tutorial and guides into site/
python3 -m http.server -d site 8000   # http://localhost:8000
```

To see both versions as they are published, `script/site-build` (about a
minute; it needs the tags, all the gems above and `gh` for the contributors)
writes them to `tmp/site-build/site`.

Publishing: [.github/workflows/pages.yml](../.github/workflows/pages.yml)
builds the two versions with `script/site-build` and deploys them
to GitHub Pages on every push to `main` that touches a page's source:
`site/` (its Markdown notes aside), `docs/guide/`, the API reference's
inputs (`cybertrain/`, `docs/api/`, `.yardopts`), the scripts that build
them or the workflow itself. It can also be run by hand. One-time setup in the repository settings: Pages → Build and deployment →
Source: **GitHub Actions**. The site is served at the custom domain
https://www.cybertrain.dev/ (set in Settings → Pages). Links between the pages
and to their assets are relative, so the site also works from any other path
(the `og:image`, `og:url`, canonical and hreflang URLs are absolute, as social
previews and search engines require). `robots.txt` points crawlers at
`sitemap.xml`, which `script/sitemap` builds in the Pages workflow (not
committed) from the pages as deployed.
A change that touches only `site/` does not run
[CI](../.github/workflows/ci.yml) (its `paths` filter; CI never checked the site),
so run `script/check-site-i18n` before pushing one.

Content rule: every command, code block and claim on these pages (the
generated ones too, through their Markdown) comes from
[README.md](../README.md), [examples/blog](../examples/blog) or
[docs/](../docs); when those change, change the site to match.
The home page carries summaries and links to the guides for detail: when a
guide becomes the canonical place for a fact, the home page keeps at most a
sentence about it.
The one exception is the quick start: its seven commands are printed in full
in the home page's hero and again in step 01 of the tutorial
([docs/guide/tutorial.md](../docs/guide/tutorial.md)), because a landing
page's command block and a tutorial's first step are each what the page is
for. Both follow [README.md](../README.md)'s quick start (the commands and
their order; the trailing comments are worded per page), and nothing checks
the three against each other: when a command changes, change all three, the
four translations of each page, and the `COMMANDS` table in
`script/og-cards`, which prints one of them on the home, tutorial and
playground social cards (then regenerate the cards, below).

The Caddyfile on `deploy.html` is a second copy of the one in
[docs/deploy.md](../docs/deploy.md) and docs/deploy.en.md, section 6-2
(without its two comments): change the three together.
The home page's Performance section (06) shows the run recorded in
[docs/benchmark.md](../docs/benchmark.md) (`bench/results/<date>.json`,
printed by `bench/report`): after a new recorded run, update its numbers in
all five languages, and the bar widths (`--f`, each bar's share of the
longest bar in its row) with them. That covers both figures, the requests
per second and the memory after the load runs (RSS, with the PSS figures in
the note under it), and the four numbers under them.

## Analytics

The Pages workflow runs `script/analytics-tag` last, which puts the Goyodomay
script (`https://www.goyodomay.com/g.js`) in the `<head>` of every page it
deploys: the hand-written ones, the guides and the API reference. Do not add
the tag to a page or a template. Redirects from old URLs and the lists YARD
loads in an `<iframe>` go without, since they would count a visit twice.

## Contributors

The home page's "Founder and contributors" section is committed with an empty
list. The Pages workflow runs `script/contributors`, which fills it on all five
home pages from GitHub's contributors, and adds the founder's GitHub picture.
Bots, AI agents and the founder are left out of the list. An agent that
commits through an ordinary GitHub account looks like a person to GitHub: add
its login to `AI_AGENTS` in the script. The pictures are saved under
`assets/contributors/` (not committed), so visitors request nothing from
GitHub. If GitHub does not answer, the deploy goes on with a warning, without
the pictures and the list, and the section keeps its link to GitHub's own
page. Do not add a person by hand, and keep the two marker comments in each
page.

## Social cards

Every page carries Open Graph and Twitter card tags: `og:title`,
`og:description` and `og:image:alt` in its own language, `og:url` and
`<link rel="canonical">` pointing at itself, and `og:image` pointing at its card,
`assets/og/<lang>/<page>.png` (`en` for the English pages; a guide's is
`index.png` unless its front matter names another). A card shows
the wordmark, the page's kicker (the home page's status line, or the header
link for the page) and headline (the tagline, or the `<h1>`), one real command
from the quick start, and the mark's train on its track. The words are read
from the pages, so when a tagline or title changes, in any language, run

```sh
script/og-cards                 # all languages; or: script/og-cards ja
```

and commit the PNGs. Run `script/guide-pages` first: the tutorial's card
reads its words from the generated page. The script needs Node and Playwright
with its Chromium, and Noto Sans JP, Noto Sans SC and Noto Sans installed for
the Japanese, Chinese and Russian cards (the comment at the top of the script has the details). Social
networks cache cards: after changing one, re-scrape the page with the
network's card validator.

## Search engines and language models

Besides the canonical, hreflang and Open Graph tags above, every page but
the API reference carries schema.org JSON-LD in its `<head>`: the home page defines the site
(`WebSite`, `@id` `https://www.cybertrain.dev/#website`) and the project
(`SoftwareSourceCode`, `#software`), and every other page is a `TechArticle`
or `WebPage` that is part of the one and about the other, with its
breadcrumbs. On the hand-written pages the block is written by hand: its
`description`, `headline` or `name` and breadcrumb name repeat the page's
`<meta name="description">`, `<title>` and breadcrumb in its language, so
change them together. The generated pages get theirs from
`script/guide-pages`, with `dateModified` from the source's last commit.

Also built at deploy and not committed: `llms.txt` and `llms-full.txt`
(`script/llms-txt`, see [llmstxt.org](https://llmstxt.org/)), an index of
the tutorial, the guides, the deploy page and the API reference with their
one-line descriptions, and the English tutorial and guides in full as
Markdown. Their text comes from [README.md](../README.md),
[docs/guide/index.md](../docs/guide/index.md) and the pages' descriptions.
`sitemap.xml` gives each page's `<lastmod>`; the API reference gets its
`lang`, canonical URL and description from `script/api-docs-head`.
`robots.txt` allows every crawler, AI crawlers included.

## Translations

The hand-written pages are also published in Japanese (`ja/`), Simplified
Chinese (`zh/`), Russian (`ru/`) and French (`fr/`), at the same file names:
`ja/deploy.html` is the Japanese `deploy.html`. English is the source;
each translation is a copy of the English page with only its text translated:

- same markup, ids, anchors and links, with `../` in front of `assets/` and
  `api/` (the API reference is English only);
- code blocks unchanged, except the `# comments` in shell blocks; inline
  `<code>` unchanged;
- app output and VS Code labels quoted in prose stay in English.

Every page carries `<link rel="alternate" hreflang>` for all five languages,
and a language menu in the header (a `<details>`, so it works without
JavaScript) and a language list in the footer that link to the same page in
each language. `assets/site.js` takes the copy button's words from
`<html lang>`, and `assets/style.css` adds Japanese and Chinese system fonts
after Archivo, which is latin only (Cyrillic falls back to the system sans).

When an English page changes, change the four translations with it, then run

```sh
script/check-site-i18n          # all languages; or: script/check-site-i18n ja
```

which fails when a translation's markup, code blocks or inline code no longer
match the English page, and lists text nodes that still look English. It covers
`index`, `deploy` and `playground` only.

The tutorial and the guides are translated in Markdown instead:
`docs/guide/<lang>/<name>.md` next to the English `docs/guide/<name>.md`, with
the same headings, code blocks and links. When an English source changes,
change the four translations in the same pull request, then run
`script/check-guide-i18n --update-sha docs/guide/<lang>/<name>.md` on each
(see [docs/guide/README.md](../docs/guide/README.md)); `script/check-guide-i18n`
without arguments lists the translations that are missing or out of date. The
generated pages carry the same hreflang links, language menu and footer list as
the hand-written ones.
