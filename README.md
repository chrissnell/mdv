# mdv

A simple and fast native Markdown viewer for macOS. It doesn't use WebKit or a browser.

<img src="docs/screenshot.png" width="720" alt="mdv showing its own README">

## Usage

```sh
# Open a file
mdv README.md

# View Markdown piped from another command
git show HEAD:README.md | mdv
mdv <(git show HEAD:README.md)
```

Images from the web aren't fetched until you click them, since loading one tells its server you opened the
document. To always load them, turn on View → Always Load Remote Images.

Mermaid diagrams are drawn in the theme's colours. Click one to enlarge it. They're drawn offline by a separate,
sandboxed process, and any that can't be drawn show as code.

## Install

```sh
brew install --cask chrissnell/tap/mdv
```

Or build it from source, which also makes mdv the default app for `.md` files:

```sh
git clone https://github.com/chrissnell/mdv.git
cd mdv
make install
```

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
  plus `marker`, `checkbox` (`.checked`), `copy` (the copy button), `placeholder` (an image not yet loaded), `diagram`, `footnote` and `summary`.
- **Classes:** alerts `.note .tip .important .warning .caution`; code `.keyword .string .comment .number .type
  .function .property .inserted .deleted`; `.frontmatter`.
- **Properties:** `color background font-family font-size font-weight font-style line-height letter-spacing
  text-align text-decoration margin padding border border-radius max-width`.
- **Units:** `px pt em rem % ch`. **Colours:** hex, `rgb()`, `hsl()`, basic names, `AccentColor`.
- **Fonts:** any installed family, plus `system-ui ui-serif ui-monospace ui-rounded`.

## License

[MIT](LICENSE). Markdown parsing by [swift-cmark](https://github.com/swiftlang/swift-cmark)
and diagrams by [mermaid-swift](https://github.com/chrissnell/mermaid-swift), under their own licences.
