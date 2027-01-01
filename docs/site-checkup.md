# Site check-up

Twice-monthly scheduled check of how the parsers handle real recipe sites.
Fixes go in `shared/tables/site-rules.json` (with a saved page in
`shared/fixtures/pages` and a test on both platforms); anything that needs
code becomes a `Site: <host> — <what fails>` issue.

## Rotation

Runs cover about 20 sites each, different ones every time. The 2026-11-20 run
was blocked entirely (proxy), so its batch 1 was run on 2026-11-21 with the
sites that were reachable; "not tested" sites go first next run.

Next run, in order: the sites still untested (lecker.de and misya.info gave no recipe link in a plain listing; mundoreceitabolos.com.br and cookpad.com are unreachable or script-rendered; panelinha, cookaround and cocinafacil stay open as issues #436, #471, #470), then re-test the 2027-01-01 sites' other recipe pages, then new sites found by web search (e.g. cucchiaio's sister sites, ricette.it, kochbar.de, recettes.tf1, receitasnestle, kurashiru's neighbours, saveur, bonappetit's new pages). The 2026-11-21
recheck from a home connection covered the 21 sites the cloud run missed; the 8 that
block a plain fetch even there (allrecipes, simplyrecipes, seriouseats, chefkoch.de,
budgetbytes, foodnetwork, halfbakedharvest, sallysbakingaddiction) can only be checked
through the app's rendered fetch.

## Runs

### 2027-01-01

Method as before (plain GET, mobile Safari user-agent, ~1.5 s apart, recipe URLs from each listing page,
`BlogPageParser.parse`, a throwaway JVM test not committed). 34 pages on 13 sites.

| Site | Result |
|---|---|
| bbc.co.uk/food (3) | pass |
| cookist.it (2) | issue #478: the photo's number "(1)" is left at the end of every step (bare text, so no `stepPhotos` marker can name it) |
| cucchiaio.it (3) | pass |
| cuisineactuelle.fr (3) | fixed (rule): a sponsored recipe ended with "Retrouvez tous nos produits U dans votre magasin U ou en Drive sur coursesu.com."; the "Anti-gaspi" tip stays, it is advice |
| delishkitchen.tv (3) | pass (ja) |
| directoalpaladar.com (1) | pass: an article with no recipe markup gives NoRecipeFound, as designed |
| essen-und-trinken.de (2) | pass (de) |
| jamieoliver.com (3) | pass |
| kingarthurbaking.com (3) | pass (tips kept apart, #432) |
| marmiton.org (3) | pass; the artichoke's one ingredient line is the site's own |
| recipetineats.com (2) | pass (groups kept); "Side salad suggestions in post." on one last step is the site's own text |
| tasteofhome.com (3) | pass; "Editor's Tip:" stays glued to the last step: advice, not noise (as Bon Appetit's "Do Ahead:") |
| tudogostoso.com.br (3) | pass (pt-br) |
| lecker.de, misya.info | not tested: no recipe link in the listing's plain HTML |
| mundoreceitabolos.com.br | blocked (no connection) |

Video links (YouTube / TikTok / Instagram): the repo still has no handling (#418 and #307 are
the open requests), so nothing to check or break.
Rules added: `cuisineactuelle.fr` stepNoise (`site-rules.json` version 4), with the fixture
`site-cuisineactuelle-buche-roulee.html` and a test on both platforms.

### 2026-12-15

Method as before: plain GET (curl, mobile Safari user-agent, ~1.5 s apart) of recipe URLs
found from each site's listing page, run through `BlogPageParser.parse` (JVM, a throwaway
test, not committed) and compared with the page. The sites marked "retest" go first next time.

| Site | Result |
|---|---|
| bonappetit.com (3) | pass; the "Do Ahead:" note is glued to the last step with a newline: advice, not noise, so no rule |
| cooking.nytimes.com (3) | pass (groups kept) |
| delish.com (3) | pass |
| epicurious.com (3) | pass (groups kept); the method repeats amounts inline, as the site writes it |
| pinchofyum.com (1) | pass (the listing's other links were not recipes) |
| onceuponachef.com (3) | pass |
| eatsmarter.de (3) | pass (de; "0.5 Bund" is the site's own) |
| receitasnestle.com.br (3) | pass (pt-br) |
| cuisine.journaldesfemmes.fr (3) | pass (fr); "2 unité oeuf" and a total of 15 min on a 15 + 35 min recipe are the site's own data |
| cocinafacil.com.mx (3) | issue #470: every JSON-LD ingredient line starts with "null", so nothing scales; its third page has no recipe data (NoRecipeFound, right) |
| cookaround.com (3) | issue #471: group headings lost (frolla, crema, decorare); a card can't line up because the equipment list sits in the same ul |
| allrecipes, simplyrecipes, seriouseats, eatingwell, foodandwine | blocked (402) |
| chefkoch.de, thekitchn, cookieandkate, damndelicious, ambitiouskitchen, justonecookbook, gimmesomeoven, themediterraneandish, sugarspunrun, yummly | blocked (403) |
| tasty.co (406), kitchenstories.com (410) | blocked |
| cuisineactuelle.fr, recipetineats.com | retest: the listing URL gave 404 |
| cookpad.com (us, jp), lecker.de, recetasderechupete.com, mundoreceitabolos.com.br, skinnytaste, natashaskitchen, cafedelites, wellplated | retest: no recipe link in the listing's plain HTML (script-rendered), or only non-recipe pages |

Video links (YouTube / TikTok / Instagram): the repo still has no handling (#418 and #307 are
the open requests), so nothing to check or break.
Rules added: none (`site-rules.json` unchanged). A cookaround.com card was tried and reverted: see #471.

### 2026-11-21 recheck from a home connection

The 21 sites the cloud run couldn't test, rechecked from the owner's Mac on a home
connection. Method: real recipe URLs from each site's home or category page, one plain GET
each (curl, a mobile Safari user-agent, `-L`, robots.txt respected, a second or two
apart), run through `BlogPageParser.parse` (JVM) and compared with the page. "Blocked" is
blocked to a plain fetch only: the app then tries its rendered fetch (and Cloudflare's
check, #220), so it is not a failure in the app.

| Site | Result |
|---|---|
| allrecipes, simplyrecipes, seriouseats | blocked (403, Dotdash Meredith's script page; home and a recipe URL) |
| chefkoch.de | blocked (403, empty body) |
| budgetbytes, halfbakedharvest, sallysbakingaddiction | blocked (403, Cloudflare "Just a moment") |
| foodnetwork | blocked (403, Akamai "Access Denied") |
| thekitchn (3) | pass; its "Recipe Notes" HowToTips become the last step, as on King Arthur (#432, commented) |
| smittenkitchen (4) | issue #437: Jetpack microdata loses the group headings; a 2015 post has no markup at all (NoRecipeFound, so the on-device pick or Clip it yourself, as designed) |
| marmiton.org (3) | pass |
| cuisineaz.com (3) | pass, but "Pour la marinade" is lost: issue #439 |
| giallozafferano.it (3) | issue #438: photo numbers in every step (like #433); group headings lost: #439 |
| lecker.de (3) | pass |
| kitchenstories.com (3) | pass |
| minimalistbaker (3) | pass (group headings kept) |
| recetasgratis.net (now recetas.elperiodico.com) (7) | fixed (rule): the video pointer and call-for-comments endings; one ending stays: issue #440 |
| panelinha.com.br (3) | issue #436: no steps on any page (HowToStep text inside a HowToDirection); its groups are lost too |
| kurashiru.com (3) | pass (ja), but its groups (鶏団子, つゆ) are lost: #439 |
| recipe.rakuten.co.jp (3) | pass (ja; the ★ marks are the site's own) |
| 750g.com (3) | fixed (rule): the brookie's Brownie and Cookie groups get their headings |

Languages were detected right on every page (fr, it, de, es, pt-br, ja; en/en-us).
Rules added (`site-rules.json` version 2): `750g.com` cards; `recetas.elperiodico.com` and
`recetasgratis.net` stepNoise ("Si quieres ver la preparación con más detalle", "Si te ha
gustado esta receta, tienes algún comentario", "Cuéntanos en los comentarios"). Rules go by
the host of the link the cook shared, not the one it redirects to, so the moved site is
listed under both. Fixtures: `site-750g-brookie`, `site-recetasgratis-*`; both pages are in
`site-check-urls.txt`.

**Follow-up: the five issues fixed** (`site-rules.json` version 3; details in `docs/decisions.md`,
"The 2026-11-21 recheck's fixes"). Each page refetched the same day to confirm its shape.

| Site | Now |
|---|---|
| panelinha.com.br | fixed (#436, parser): each HowToStep's HowToDirection is its step; 7 steps on the banana cake. Groups still lost (no card can pick them) |
| smittenkitchen | fixed (#437): site cards now run on a microdata recipe; "Crispy Onions:", "Mushroom Sauce:", "Assembly:" |
| giallozafferano.it | groups fixed (#439, a `trustHeading` card); photo numbers (#438) now point at the step photos read from its page, the text as written |
| cuisineaz.com | fixed (#439): "Pour la marinade:" (a `trustHeading` card with `amount`) |
| kurashiru.com | left (#439 stays open): its group element's class is a build hash, so no card |
| recetas.elperiodico.com / recetasgratis.net | fixed (#440): a last step that only points at a video goes whole (`wholeStepNoise`) |

Fixtures: `site-smittenkitchen-green-bean-casserole`, `site-giallozafferano-arancini`,
`site-cuisineaz-baeckeoffe`, `site-recetasgratis-galletas-avena`, `jsonld/panelinha-*`; each page
is in `site-check-urls.txt`.

### 2026-11-21

Method: plain GET of recipe URLs found from each site's listing page, run
through `BlogPageParser.parse` (JVM) and compared with the JSON-LD.

| Site | Result |
|---|---|
| bbc.co.uk/food (3) | pass |
| recipetineats.com (3) | pass (group headings kept) |
| jamieoliver.com (3) | pass |
| tasteofhome.com (3) | pass; "Editor's Tip:" sits inside steps, which is the site's own method text, so no rule |
| delish.com (3) | pass; the "Make Ahead" note is its own last step |
| essen-und-trinken.de (3) | pass |
| cucchiaio.it, misya.info (3 each) | pass |
| tudogostoso.com.br (3) | pass |
| delishkitchen.tv (3) | pass |
| directoalpaladar.com (3) | pass (the method is one step, as the site gives it) |
| kingarthurbaking.com (3) | issue #432: HowToTip entries become steps |
| cookist.it (3) | issue #433: photo markers "(1)" left in steps |
| marmiton.org, cuisineaz.com | pages found were roundups, not recipes; retest |
| allrecipes, simplyrecipes, seriouseats | blocked (HTTP 402) |
| chefkoch.de, budgetbytes, foodnetwork, halfbakedharvest, sallysbakingaddiction, thekitchn | blocked (403) |
| smittenkitchen | blocked (429) |
| giallozafferano, lecker, kitchenstories, minimalistbaker, recetasgratis, panelinha, kurashiru, rakuten, 750g | no recipe page found from the listing; retest |

Video links: the repo has no YouTube, TikTok or Instagram handling, so
nothing to check or break.
Rules added: none (`site-rules.json` unchanged).

### 2026-11-20 — nothing could be tested

Every outbound request to a recipe site was refused by the session's egress
proxy (HTTP 403 on CONNECT; allrecipes, chefkoch, bbc.co.uk, seriouseats,
marmiton, giallozafferano, cookpad, budgetbytes, youtube.com, reddit.com
all failed). Fix: allow those hosts in the cloud environment's network
settings, or run the check-up in an environment with unrestricted network.

No open issue is a site report (#321 and #314 are feature requests).

| Site | Result |
|---|---|
| All 20 in batch 1 | blocked (proxy) |

Video links (YouTube / TikTok / Instagram): not checked, same reason.
Rules added: none.
