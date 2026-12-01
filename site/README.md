# Application website

This is a static Chinese-first project page. GitHub Pages serves this directory
directly; there is no build step, third-party script, font CDN or API key.

- `index.html` contains the project overview and download links.
- `style.css` defines the responsive layout, focus states and reduced-motion behavior.
- `script.js` powers screenshot tabs, keyboard tab navigation, scroll reveals and reading progress.
- `app-icon.png` reuses the application's Windows icon for the page and navigation.

The hero preview uses the current client captures. Keep its image paths in
`index.html` and `script.js` in sync. Local site assets and internal links are
relative so the site works at the repository's GitHub Pages path.

For a local preview, run `python -m http.server 8080 --directory site` from the
repository root, then open `http://localhost:8080`.
