# mdv

mdv opens Markdown files in their own window on your Mac. Run `mdv README.md` in a terminal, or
double-click a file in Finder. You can change how it looks with CSS.

<img src="docs/screenshot.png" width="720" alt="mdv showing its own README">

```sh
make install          # /Applications/mdv.app, /opt/homebrew/bin/mdv, default app for .md
mdv README.md
git show HEAD:README.md | mdv
mdv --theme github README.md
```

Needs an Apple silicon Mac with macOS 26 or later, and Xcode to build.

`make install APPDIR=~/Applications BINDIR=~/bin` installs elsewhere; `make test` runs the tests.

GitHub-flavoured Markdown: tables, task lists, footnotes, alerts, front matter, highlighted code,
images and common inline HTML. Windows reload when the file changes on disk.

Keys: `space`/`shift-space` page, `j`/`k` scroll, `g`/`G` top/bottom, `⌘F` find, `⌘+`/`⌘-`/`⌘0` zoom.

## Themes

A theme is a CSS file in `~/.config/mdv/themes`, chosen from View → Theme or with `--theme`.
`tide` is the default; `tide-futura`, `github`, `manuscript` and `plain` are also included.
Yours layers over [`plain`](Sources/MDVCore/BaseStyle.swift), so it only states what changes,
and it reloads as you save. Start small:

```css
:root { --link: #b4482b; }
@media (prefers-color-scheme: dark) { :root { --link: #ff9d7a; } }
body { font-family: "Avenir Next", system-ui; font-size: 16px; max-width: 680px; }
pre  { border: 1px solid var(--line); }
```

`@import "tide.css";` at the top builds on another theme instead.

This is a subset of CSS, not a browser:

- **Selectors:** elements, `.class`, descendants, `tr:nth-child(even)`. `>` is treated as a descendant.
- **Elements:** `body h1`–`h6 p a strong em del code pre kbd mark sub sup ul ol li blockquote table tr th td hr`,
  plus `marker`, `checkbox` (`.checked`), `copy` (the copy button), `footnote` and `summary`.
- **Classes:** alerts `.note .tip .important .warning .caution`; code `.keyword .string .comment .number .type
  .function .property .inserted .deleted`; `.frontmatter`.
- **Properties:** `color background font-family font-size font-weight font-style line-height letter-spacing
  text-align text-decoration margin padding border border-radius max-width`.
- **Units:** `px pt em rem % ch`. **Colours:** hex, `rgb()`, `hsl()`, basic names, `AccentColor`.
- **Fonts:** any installed family, plus `system-ui ui-serif ui-monospace ui-rounded`.

## License

[MIT](LICENSE). Markdown parsing by [swift-cmark](https://github.com/swiftlang/swift-cmark), under its own licence.
