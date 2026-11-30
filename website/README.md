# zipsqueal website

The marketing site for zipsqueal (#34). Plain static HTML and CSS: no build step, no dependencies, no third-party requests (the CSP in `vercel.json` allows only this site's own files).

- Look and voice come from the repo root `DESIGN.md` and `PRODUCT.md`.
- `assets/icon.svg` is a copy of the canonical app icon (favicon, header). `assets/course-mark.svg` is the marketing-only course mark, used large in the hero only. Keep both in sync with `assets/` at the repo root.
- Nothing here is part of the Swift package, `swift test`, `bundle.sh` or `check-no-network.sh`.

Preview locally: `python3 -m http.server -d website 8794`, then open http://localhost:8794.

Deploy: a Vercel project with `website/` as its root directory and no build command. Production and the domain wait for the owner's OK.
