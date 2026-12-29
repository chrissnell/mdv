/// The `plain` look. Themes cascade on top, so they only state what they change.
public let baseCSS = """
:root {
  --text: #1d1d1f; --muted: #6e6e73; --faint: #a1a1a6;
  --bg: #ffffff; --surface: #f6f6f8; --line: #e3e3e8;
  --link: #0a66d6;
  --keyword: #ad3da4; --string: #c4321f; --comment: #7b8794; --number: #2f3fd0;
  --type: #3e7d8c; --function: #326d74; --property: #7a4fb5;
  --note: #0a66d6; --tip: #1f8a4c; --important: #8250df; --warning: #b26a00; --caution: #cf222e;
}
@media (prefers-color-scheme: dark) {
  :root {
    --text: #e6e6ea; --muted: #9a9aa2; --faint: #66666e;
    --bg: #1c1c1f; --surface: #27272b; --line: #38383e;
    --link: #6cb2ff;
    --keyword: #ff7ab2; --string: #ff8170; --comment: #7f8c98; --number: #d9c97c;
    --type: #7fd6df; --function: #78c2b3; --property: #b99cf0;
    --note: #6cb2ff; --tip: #5bd18b; --important: #b994ff; --warning: #f0b24b; --caution: #ff7b72;
  }
}

body {
  font-family: system-ui; font-size: 15px; line-height: 1.6;
  color: var(--text); background: var(--bg);
  max-width: 720px; padding: 28px 40px 64px;
}
p { margin: 0 0 1em; }
h1, h2, h3, h4, h5, h6 { font-weight: 650; line-height: 1.25; margin: 1.6em 0 0.6em; }
h1 { font-size: 2em; font-weight: 700; letter-spacing: -0.02em; margin: 1.2em 0 0.6em; }
h2 { font-size: 1.5em; letter-spacing: -0.012em; }
h3 { font-size: 1.2em; }
h4 { font-size: 1em; }
h5 { font-size: 0.9em; }
h6 { font-size: 0.87em; color: var(--muted); }

a { color: var(--link); }
strong { font-weight: 650; }
em { font-style: italic; }
del { text-decoration: line-through; color: var(--muted); }
sub, sup { font-size: 0.78em; }
mark { background: #ffe58f; color: #1d1d1f; }

code { font-family: ui-monospace; font-size: 0.87em; background: var(--surface); padding: 2px 4px; border-radius: 5px; }
kbd { font-family: ui-monospace; font-size: 0.85em; color: var(--muted); }
pre { background: var(--surface); padding: 14px 16px; margin: 0.4em 0 1.2em; border-radius: 9px; line-height: 1.5; font-size: 0.87em; }
pre code { background: none; padding: 0; font-size: 1em; }
diagram { padding: 6px 0; margin: 0.4em 0 1.2em; text-align: center; }
copy { color: var(--muted); }
placeholder { color: var(--muted); background: var(--surface); border: 1px solid var(--line); border-radius: 6px; }
.frontmatter { color: var(--muted); margin: 0 0 2em; }

.keyword { color: var(--keyword); }
.string { color: var(--string); }
.comment { color: var(--comment); }
.number { color: var(--number); }
.type { color: var(--type); }
.function { color: var(--function); }
.property { color: var(--property); }
.inserted { color: var(--tip); }
.deleted { color: var(--caution); }

ul, ol { padding-left: 1.7em; margin: 0 0 1em; }
li ul, li ol { margin: 0.25em 0 0; }
li p { margin: 0 0 0.25em; }
li { margin: 0.25em 0 0.25em; }
marker { color: var(--muted); }
checkbox { color: var(--faint); font-size: 1em; }
checkbox.checked { color: var(--link); }

blockquote { border-left: 3px solid var(--line); padding: 2px 0 2px 16px; margin: 0 0 1.2em; color: var(--muted); }
blockquote h6 { font-size: 0.93em; margin: 0 0 0.3em; }
.note, .tip, .important, .warning, .caution { color: var(--text); }
.note { border-left: 3px solid var(--note); }
.tip { border-left: 3px solid var(--tip); }
.important { border-left: 3px solid var(--important); }
.warning { border-left: 3px solid var(--warning); }
.caution { border-left: 3px solid var(--caution); }
.note h6 { color: var(--note); }
.tip h6 { color: var(--tip); }
.important h6 { color: var(--important); }
.warning h6 { color: var(--warning); }
.caution h6 { color: var(--caution); }

table { font-size: 0.93em; line-height: 1.45; margin: 0.4em 0 1.4em; }
th, td { padding: 7px 12px; border-bottom: 1px solid var(--line); }
th { font-weight: 600; }

hr { border-bottom: 1px solid var(--line); margin: 2em 0; }
footnote { font-size: 0.87em; color: var(--muted); }
summary { font-weight: 600; margin: 0 0 0.5em; }
"""
