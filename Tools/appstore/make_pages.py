#!/usr/bin/env python3
"""Builds the public pages Apple requires, from the same policy the app shows.
   python3 Tools/appstore/make_pages.py [you@example.com]
With no email, people are pointed at the GitHub repo's Issues page.
"""
import html, pathlib, sys

root = pathlib.Path(__file__).resolve().parents[2]
ISSUES = "https://github.com/parispremdas/hear/issues"
email = sys.argv[1] if len(sys.argv) > 1 else ""
contact = (f'email <a href="mailto:{html.escape(email)}">{html.escape(email)}</a>' if email
           else f'open an issue at <a href="{ISSUES}">{ISSUES.removeprefix("https://")}</a> (needs a free GitHub account)')

STYLE = """<style>
:root { color-scheme: light dark; }
body { font: 18px/1.55 -apple-system, BlinkMacSystemFont, "Helvetica Neue", Arial, sans-serif;
       max-width: 38rem; margin: 0 auto; padding: 2rem 1.25rem 4rem; }
h1 { font-size: 1.8rem; line-height: 1.2; margin: 0 0 1.25rem; }
</style>"""


def page(title, body):
    return (f'<!doctype html>\n<html lang="en"><head><meta charset="utf-8">'
            f'<meta name="viewport" content="width=device-width, initial-scale=1">'
            f"<title>{title}</title>{STYLE}</head>\n<body>\n<h1>{title}</h1>\n{body}\n</body></html>\n")


paras = [p.strip().replace("\n", " ") for p in (root / "Verbatim/Resources/Privacy.txt").read_text().split("\n\n") if p.strip()]
body = []
for p in paras:
    if p.startswith("Questions."):
        p = f"Questions. Please {contact}."
        body.append(f"<p>{p}</p>")
    else:
        body.append(f"<p>{html.escape(p)}</p>")
out = root / "AppStore/site"
out.mkdir(parents=True, exist_ok=True)
(out / "privacy.html").write_text(page("Hear: Privacy Policy", "\n".join(body)))
(out / "support.html").write_text(page("Hear: Support", f"""<p>Hear shows live captions of what people say, on your iPhone.</p>
<p><strong>Need help or found a problem?</strong> Please {contact}.</p>
<p><strong>The speech model won't download.</strong> Connect to Wi-Fi, keep Hear open, and tap Try again. The download is about 610 MB and only happens once.</p>
<p><strong>No captions appear.</strong> Check that Hear is allowed to use the microphone in the iPhone's Settings, under Apps, then Hear.</p>
<p><strong>Where are my captions saved?</strong> They aren't. Hear keeps nothing: when you press Stop, the words are gone.</p>
<p><a href="privacy.html">Privacy Policy</a></p>"""))
print("wrote", ", ".join(sorted(f.name for f in out.glob("*.html"))), "| contact:", email or ISSUES)
