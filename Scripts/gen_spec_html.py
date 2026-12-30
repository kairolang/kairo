#!/usr/bin/env python3
"""Merge the pages of the compiler specification into one self-contained HTML file.

    python3 Scripts/gen_spec_html.py [--spec-dir DIR] [--out FILE]

README.md is the root: its title is the page's only <h1>, and every other page is one
level below it, in the order README.md first links them. A link between pages points
into the merged file, at the anchor GitHub gives the same heading. A link with no
target is printed as `dangling` and does not fail the run.

Needs markdown-it-py.
"""
import argparse
import collections
import html
import re
import sys
import textwrap
from pathlib import Path
from urllib.parse import unquote

from markdown_it import MarkdownIt

ROOT = Path(__file__).resolve().parent.parent

STYLE = r""":root{color-scheme:light dark;--line:light-dark(#d9dce1,#3a3f47);--strong:light-dark(#9aa1ac,#6b7380);--soft:light-dark(#f4f5f7,#22262c);--link:light-dark(#0b5cad,#7db7f5);--quiet:light-dark(#5b6270,#a4abb8);--mark:light-dark(#fff3c4,#4a3f16)}html{scroll-padding-top:1rem}body{margin:0;font:16px/1.6 system-ui,sans-serif}main{max-width:50rem;margin:0 auto;padding:2.5rem 1.25rem 90vh}h1,h2,h3,h4,h5,h6{line-height:1.25;margin:0 0 .6em}section>section{margin-top:2.5rem}section>h2{border-bottom:2px solid var(--strong);padding-bottom:.3em}section>:is(h3,h4,h5,h6){border-bottom:1px solid var(--line);padding-bottom:.3em}section:target>:is(h1,h2,h3,h4,h5,h6),a[id]:target+*{background:var(--mark)}a{color:var(--link)}.copy{text-decoration:none;color:var(--quiet);opacity:.45;display:inline-block;min-width:1.5rem;min-height:1.5rem;text-align:center}:is(h1,h2,h3,h4,h5,h6):hover .copy,.copy:focus{opacity:1}code{background:var(--soft);padding:.1em .35em;border-radius:4px;font-size:.88em;overflow-wrap:anywhere}pre{background:var(--soft);padding:1rem;border-radius:8px;overflow-x:auto}pre code{padding:0;background:none}table{border-collapse:collapse;display:block;overflow-x:auto}th,td{border:1px solid var(--line);padding:.4rem .7rem;text-align:left;vertical-align:top}blockquote{margin:0;padding-left:1rem;border-left:3px solid var(--line)}img{max-width:100%}nav{font-size:.875rem;line-height:1.4;padding:1rem;border-bottom:1px solid var(--line);max-height:40vh;overflow:auto;box-sizing:border-box}nav ul{list-style:none;margin:0;padding:0}nav ul ul{padding-left:.9rem}nav p{font-weight:600;margin:1rem 0 .3rem}nav a{color:inherit;text-decoration:none;display:inline-block;padding:.15rem .4rem;border-radius:4px}nav a:hover{text-decoration:underline}nav a[aria-current]{background:var(--soft);color:var(--link);font-weight:600}nav summary{cursor:pointer}nav summary a{box-sizing:border-box;max-width:calc(100% - 1.25rem);vertical-align:top}nav li:not(:has(>details)){padding-left:.9rem}.documents>summary{font-weight:600}.fold{position:fixed;top:.5rem;left:.5rem;z-index:1;font:inherit;line-height:1;width:2rem;height:2rem;border:1px solid var(--line);border-radius:6px;background:var(--soft);color:inherit;cursor:pointer}nav.folds{padding-top:3rem}nav[hidden]{display:none}.skip{position:absolute;left:-99rem}.skip:focus{left:1rem;top:1rem;background:var(--soft);padding:.5rem 1rem;z-index:2}#said{position:fixed;right:1rem;bottom:1rem;margin:0;padding:.5rem 1rem;border-radius:8px;background:light-dark(#22262c,#f4f5f7);color:light-dark(#fff,#111)}#said:empty{display:none}@media(min-width:64rem){body:not(:has(nav[hidden])){display:grid;grid-template-columns:19rem minmax(0,1fr)}nav{position:sticky;top:0;height:100vh;max-height:none;border-bottom:0;border-right:1px solid var(--line)}main{width:100%;box-sizing:border-box}}@media print{main{padding-bottom:0}nav,.fold,.copy,#said{display:none}body{display:block}}"""

SCRIPT = r"""
const nav = document.querySelector('nav'), said = document.getElementById('said');
const links = new Map([...nav.querySelectorAll('.headings a')].map(a => [a.getAttribute('href').slice(1), a]));
const sections = [...document.querySelectorAll('main section[id]')];
let back, now, opened = [], waiting = false;
const fold = document.createElement('button');
fold.className = 'fold';
fold.type = 'button';
fold.textContent = '☰';
function folded(yes) {
  nav.hidden = yes;
  fold.setAttribute('aria-expanded', !yes);
  fold.title = yes ? 'Show the contents' : 'Hide the contents';
  fold.setAttribute('aria-label', fold.title);
}
// A browser may refuse to remember anything for a file.
function remember(value) { try { return value === undefined ? localStorage.getItem('folded') : localStorage.setItem('folded', value); } catch { return null; } }
nav.classList.add('folds');
nav.before(fold);
folded(remember() === 'yes');
fold.addEventListener('click', () => {
  // The text stays where the reader was, although its lines get another length.
  const at = sections.findLast(s => s.getBoundingClientRect().top <= 32), was = at?.getBoundingClientRect().top;
  folded(!nav.hidden);
  // In a narrow window the list is at the top, so showing it means going there, and hiding it means coming back.
  if (!nav.hidden && nav.getBoundingClientRect().bottom <= 0) {
    back = at;
    nav.scrollIntoView();
  } else if (nav.hidden && back) {
    back.scrollIntoView();
    back = undefined;
  } else if (at) scrollBy(0, at.getBoundingClientRect().top - was);
  remember(nav.hidden ? 'yes' : 'no');
  follow();
});
function follow() {
  waiting = false;
  const line = 2 * parseFloat(getComputedStyle(document.documentElement).fontSize);
  let at;
  for (const s of sections) if (s.getBoundingClientRect().top <= line) at = s; else break;
  const link = at && links.get(at.id);
  if (link === now) return;
  if (now) now.removeAttribute('aria-current');
  now = link;
  const around = [];
  if (link) {
    link.setAttribute('aria-current', 'location');
    for (let d = link.closest('details'); d; d = d.parentElement.closest('details')) around.push(d);
  }
  opened.filter(d => !around.includes(d)).forEach(d => d.open = false);
  opened = around.filter(d => !d.open || opened.includes(d));
  around.forEach(d => d.open = true);
  if (link) {
    const a = link.getBoundingClientRect(), n = nav.getBoundingClientRect();
    if (a.top < n.top || a.bottom > n.bottom) nav.scrollTop += a.top - n.top - n.height / 3;
  }
}
addEventListener('scroll', () => { if (!waiting) { waiting = true; requestAnimationFrame(follow); } }, { passive: true });
addEventListener('resize', follow);
follow();
function copyByHand(text) {
  const t = document.createElement('textarea');
  t.value = text;
  document.body.append(t);
  t.select();
  const ok = document.execCommand('copy');
  t.remove();
  if (!ok) throw new Error('not copied');
}
let quiet;
document.querySelector('main').addEventListener('click', async e => {
  const a = e.target.closest('.copy');
  if (!a || e.ctrlKey || e.metaKey || e.shiftKey) return;
  try {
    try { await navigator.clipboard.writeText(a.href); } catch { copyByHand(a.href); }
    said.textContent = 'Link copied';
  } catch { said.textContent = 'The link is in the address bar'; }
  clearTimeout(quiet);
  quiet = setTimeout(() => said.textContent = '', 2000);
});
"""


def plain(inline):
    return "".join(t.content for t in inline.children if t.type in ("text", "code_inline"))


def slug(text, taken):
    # GitHub's heading anchor, a repeat gets -1, -2
    base = re.sub(r"[^\w\- ]", "", text.lower()).replace(" ", "-")
    out, n = base, 0
    while out in taken:
        n += 1
        out = f"{base}-{n}"
    taken.add(out)
    return out


def contents(nodes):
    out = ["<ul>"]
    for ident, text, children in nodes:
        link = f'<a href="#{ident}">{text}</a>'
        if children:
            out += [f"<li><details><summary>{link}</summary>", contents(children), "</details></li>"]
        else:
            out.append(f"<li>{link}</li>")
    out.append("</ul>")
    return "\n".join(out)


def main():
    cli = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    cli.add_argument("--spec-dir", type=Path, default=ROOT / "Compiler" / "Spec")
    cli.add_argument("--out", type=Path, default=ROOT / "build" / "spec" / "kairo-spec.html")
    args = cli.parse_args()

    # raw HTML is off, a `<T>` in prose is text and not a tag
    md = MarkdownIt("commonmark", {"html": False}).enable("table")
    sources = {p.name: p.read_text(encoding="utf-8") for p in sorted(args.spec_dir.glob("*.md"))}
    if "README.md" not in sources:
        sys.exit(f"gen_spec_html: no README.md in {args.spec_dir}")
    grammar = args.spec_dir / "Grammar.ebnf"
    if grammar.is_file():
        # indented, so nothing in the grammar can end the block
        body = textwrap.indent(grammar.read_text(encoding="utf-8"), "    ", lambda line: True)
        sources[grammar.name] = "# Grammar\n\n" + body
    stems = {name: Path(name).stem.lower() for name in sources}

    pages = {}
    for name, text in sources.items():
        if not text.startswith("# "):
            # every page needs a heading to be linked to
            text = f"# {Path(name).stem}\n\n{text}"
        pages[name] = md.parse(text)

    linked = [t.attrGet("href").partition("#")[0].removeprefix("./")
              for b in pages["README.md"] for t in b.children or [] if t.type == "link_open"]
    order = list(dict.fromkeys(["README.md", *(n for n in linked if n in pages), *sorted(pages)]))

    # first every heading gets its id and every link its target, then the pages are rendered
    headings, links = {}, []
    ids = ["text", "said"]  # the template's own
    alias = {}  # a page's title anchor is the page itself
    for name in order:
        stem, taken = stems[name], set()
        for i, t in enumerate(pages[name]):
            if t.type == "heading_open":
                text = plain(pages[name][i + 1])
                anchor = slug(text, taken)
                if i == 0:
                    alias[f"{stem}-{anchor}"] = stem
                headings[name, i] = (stem if i == 0 else f"{stem}-{anchor}", text)
                ids.append(headings[name, i][0])
            for link in t.children or []:
                if link.type != "link_open":
                    continue
                href = link.attrGet("href")
                if re.match(r"[a-zA-Z][\w+.-]*:", href):
                    continue
                file, hashed, frag = href.partition("#")
                file = file.removeprefix("./")
                if file in stems:
                    target = f"{stems[file]}-{unquote(frag)}" if frag else stems[file]
                elif not file and frag:
                    target = f"{stem}-{unquote(frag)}"
                else:
                    continue
                links.append((name, unquote(href), target, link))

    repeated = [i for i, n in collections.Counter(ids).items() if n > 1]
    if repeated:
        sys.exit(f"gen_spec_html: repeated id: {', '.join(repeated)}")

    known, dangling = set(ids), 0
    for name, href, target, link in links:
        target = alias.get(target, target)
        link.attrSet("href", f"#{target}")
        if target not in known:
            dangling += 1
            print(f"dangling: {name}: {href}", file=sys.stderr)

    out, depths, sections, title = [], [], 0, ""
    tree = []
    parents = [(1, tree)]  # (level, children) of every open heading in the contents
    for name in order:
        tokens, done = pages[name], 0
        for i, t in enumerate(tokens):
            if t.type != "heading_open":
                continue
            ident, text = headings[name, i]
            level = min(int(t.tag[1]) + (name != "README.md"), 6)
            if t.level:
                # inside a quote or a list, a section cant open there
                t.tag = tokens[i + 2].tag = f"h{level}"
                t.attrSet("id", ident)
                continue
            out.append(md.renderer.render(tokens[done:i], md.options, {}))
            done = i + 3
            while depths and depths[-1] >= level:
                out.append("</section>\n")
                depths.pop()
            depths.append(level)
            sections += 1
            label = html.escape(text)
            inner = md.renderer.renderInline(tokens[i + 1].children, md.options, {})
            out.append(
                f'<section id="{ident}">\n<h{level}>{inner} <a class="copy" href="#{ident}" '
                f'aria-label="Copy the link to {label}" title="Copy the link">#</a></h{level}>\n')
            if level == 1:
                title = title or label
                continue
            while parents[-1][0] >= level:
                parents.pop()
            node = (ident, label, [])
            parents[-1][1].append(node)
            parents.append((level, node[2]))
        out.append(md.renderer.render(tokens[done:], md.options, {}))
    out.append("</section>\n" * len(depths))

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<!-- Style sheet and script by @jrcarl624. -->
<title>{title}</title>
<style>{STYLE}</style>
</head>
<body>
<a class="skip" href="#text">Skip to the text</a>
<nav aria-label="Contents">
<p>On this page</p>
<div class="headings">
{contents(tree)}
</div>
</nav>
<main id="text">
{"".join(out)}</main>
<p id="said" role="status"></p>
<script>{SCRIPT}</script>
</body>
</html>
""", encoding="utf-8")
    print(f"{len(pages)} pages, {sections} sections, {len(links)} links rewritten, {dangling} dangling: {args.out}")


if __name__ == "__main__":
    main()
