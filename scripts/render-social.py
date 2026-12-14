"""Render the share preview from the actual landing page and local artwork.

Requires Playwright for Python and Chrome. No deployed site or analytics needed.
"""
import base64
import json
from pathlib import Path
from playwright.sync_api import sync_playwright

WEB = Path(__file__).resolve().parents[1] / 'server' / 'web'
PREVIEW_URL = 'https://localhost/'
STYLE = """
  .wrap { width: 1080px; }
  header.topbar { position: absolute; top: 36px; left: 63px; width: 400px; border: none; }
  nav, .edition, .intro .actions, .support, .poke-hint, .ribbon, .section, .duel-strip,
  .group, footer, dialog, noscript { display: none !important; }
  .hero { height: 630px; padding: 0; }
  .intro { padding-top: 58px; }
  .intro p { font-weight: 750; font-size: 27px; max-width: none; }
  .hero .support { display: flex !important; font-size: 17px; margin-top: 22px; }
  h1 { font-size: 95px; letter-spacing: -.035em; }
  .stage { transform: scale(1.08); }
  *, *::before, *::after { animation: none !important; }
"""


def static_preview(route):
    name = route.request.url.removeprefix(PREVIEW_URL).partition('?')[0]
    if name == '':
        template = (WEB / 'index.html').read_text(encoding='utf-8')
        markup = template.replace('__GOOSE_ART__', (WEB / 'goose.svg').read_text(encoding='utf-8'))
        route.fulfill(content_type='text/html;charset=utf-8', body=markup)
    elif name in ('styles.css', 'favicon.svg', 'headline.woff2', 'goose.png', 'poster.js', 'qr.js'):
        route.fulfill(path=WEB / name)
    else:
        route.abort()


if __name__ == '__main__':
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel='chrome', headless=True)
        page = browser.new_page(viewport={'width': 1200, 'height': 630})
        page.route('**/*', static_preview)
        page.goto(PREVIEW_URL, wait_until='networkidle')
        page.add_style_tag(content=STYLE)
        page.locator('.intro p').evaluate("p => p.textContent='养只大鹅，和朋友比谁先坐直 5 分钟。'")
        page.evaluate('document.fonts.ready')
        page.screenshot(path=WEB / 'social.png')
        # Generate the same anonymous poster as the public share button.
        uri = page.evaluate("""async () => {
          const {drawPoster} = await import('/poster.js');
          const canvas = document.createElement('canvas');
          await drawPoster(canvas, {kind:'play',url:'https://goose.crazymaxcode.com/#play'});
          return canvas.toDataURL();
        }""")
        poster = WEB.parents[1] / 'docs' / 'HonkSpine-play.png'
        poster.parent.mkdir(exist_ok=True)
        poster.write_bytes(base64.b64decode(uri.split(',')[1]))
        labels = json.loads((WEB / 'stickers.json').read_text(encoding='utf-8'))
        draw = Path(__file__).with_name('draw-stickers.js').read_text(encoding='utf-8')
        stickers = page.evaluate('(' + draw + ')', {
            'avatar': (WEB / 'favicon.svg').read_text(encoding='utf-8'),
            'bird': (WEB / 'goose.svg').read_text(encoding='utf-8'),
            'labels': labels,
        })
        (WEB / 'stickers').mkdir(exist_ok=True)
        for key, png in stickers.items():
            (WEB / 'stickers' / (key + '.png')).write_bytes(base64.b64decode(png.split(',')[1]))
        browser.close()
