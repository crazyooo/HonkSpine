#!/usr/bin/env python3
"""Exercise actual mouse, keyboard and touch paths on an isolated local board.
Install Playwright for Python and Chrome. Pass --webkit to run with Playwright WebKit.
OpenCV and zxing-cpp (optional) decode PNGs.
"""
import json
import os
import secrets
import sys
import threading
import uuid
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.parse import quote

from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
os.environ['HONK_QUIET'] = '1'
from server import app

try:
    import cv2
except ImportError:
    cv2 = None
try:
    import zxingcpp
except ImportError:
    zxingcpp = None

WEBKIT = '--webkit' in sys.argv
OUT = ROOT / '.build' / ('webkit-check' if WEBKIT else 'web-check')
OUT.mkdir(exist_ok=True, parents=True)


def preview(subject, filename):
    # Playwright's WebKit screenshot helper inserts an inline stylesheet,
    # blocked by the production CSP. Keep that policy and console assertions
    # intact. On both engines we still download and decode the actual posters.
    if not WEBKIT:
        subject.screenshot(path=OUT / filename, animations='disabled')


def make_room(db):
    def account():
        return dict(user_uuid=str(uuid.uuid4()), auth_token=secrets.token_urlsafe(32))
    alice, bob = account(), account()
    status, room = db.create_room({**alice, 'room_name': '办公室 <A> & B'})
    assert status == 200
    code = room['room_code']
    assert db.join_room({**bob, 'room_code': code})[0] == 200
    for user, name, streak in ((alice, '猫 <b> & 🐱', 330), (bob, '天天摸鱼的大鹅', 99)):
        db.heartbeat({**user, 'room_code':code, 'nickname':name,
                      'longest_streak':streak, 'today_xp':streak // 6, 'share_global':user == alice})
    return code


def export_card(page, name, expected):
    btn = page.locator('#save-poster')
    expect(btn).to_be_enabled()
    expect(page.locator('.card')).to_have_js_property('naturalWidth', 1080)
    page.wait_for_timeout(250)
    preview(page.locator('#modal'), name + '-dialog.png')
    with page.expect_download() as download:
        btn.click()
    path = OUT / (name + '.png')
    download.value.save_as(path)
    data = path.read_bytes()
    assert data[:8] == b'\x89PNG\r\n\x1a\n' and len(data) > 30000
    if cv2 is not None:
        img = cv2.imread(str(path))
        assert img.shape[:2] == (1440, 1080)
        if zxingcpp:
            result = zxingcpp.read_barcode(img).text
        else:
            result = cv2.QRCodeDetector().detectAndDecode(img)[0]
            if not result:
                result = cv2.QRCodeDetector().detectAndDecode(img[1105:1371, 728:994])[0]
        assert result == expected, (result, expected)
    print('✓',name,'poster', 'and QR' if cv2 else '(without QR decoder)')


def tests(browser, origin, room):
    errors = []
    requests = []
    def start(width, height, touch=False):
        page = browser.new_page(viewport={'width':width,'height':height}, is_mobile=touch, has_touch=touch)
        page.set_default_timeout(5000)
        page.on('pageerror', lambda e: errors.append(str(e)))
        page.on('request', lambda r: requests.append((r.method, r.url)))
        page.on('console', lambda m: errors.append(m.text[:100]) if m.type=='error' else None)
        # Never overwrite the computer's real clipboard, even when the test is run by hand.
        page.add_init_script("""Object.defineProperty(navigator,'clipboard',{ configurable:true,
                               value:{writeText:async text=>{window.copied=text}}})""")
        return page
    page = start(1440,900)
    page.goto(origin+'/',wait_until='networkidle')
    page.evaluate('document.fonts.ready')
    expect(page.locator('#counts')).to_have_text('1 人 · 1 人在线')
    expect(page.locator('#rows')).to_contain_text('猫 <b> & 🐱')
    assert page.locator('#rows b').count() == 0
    preview(page, 'desktop.png')
    page.locator('.mascot').click()
    expect(page.locator('.squawk')).to_contain_text('坐直')
    page.locator('[data-phase="warn"]').click()
    expect(page.locator('.clock')).to_have_text('00:15')
    page.locator('[data-phase="parry"]').click()
    expect(page.locator('.clock')).to_have_text('00:02')
    page.locator('.preview-link').click()
    expect(page.locator('.demo-screen > a img')).to_have_js_property('naturalWidth', 960)
    expect(page.locator('[data-demo="desk"]')).to_have_attribute('aria-pressed', 'true')
    preview(page.locator('#modal'), 'demo-console.png')
    page.locator('[data-demo="full"]').click()
    expect(page.locator('.demo-alert strong')).to_have_text('坐直啦！')
    expect(page.locator('.demo-goose svg')).to_be_visible()
    assert page.locator('#pupils').count() == 1
    preview(page.locator('#modal'), 'demo-full.png')
    page.locator('#demo-recover').click()
    expect(page.locator('.demo-alert strong')).to_have_text('保持住！')
    expect(page.locator('.demo-smile')).to_be_visible()
    expect(page.locator('#demo-meter')).not_to_have_js_property('value', 0)
    page.locator('[data-demo="corner"]').click()
    expect(page.locator('.demo-alert strong')).to_have_text('坐直啦！')
    expect(page.locator('.demo-smile')).to_be_hidden()
    assert page.locator('#demo-meter').evaluate('(meter) => meter.value') == 0
    page.locator('#demo-copy').click()
    assert page.evaluate("window.copied").endswith(origin+'/#preview=corner')
    page.locator('#demo-recover').click()
    expect(page.locator('.demo-shade')).to_be_hidden()
    expect(page.locator('#demo-hint')).to_contain_text('已收起')
    page.keyboard.press('Escape')
    page.locator('[data-download]').first.click()
    assert page.evaluate("new Set([...document.querySelectorAll('[id]')].map(e=>e.id)).size === document.querySelectorAll('[id]').length")
    tag = 'v' + json.loads((ROOT/'windows/package.json').read_text())['version']
    for id, filename in [('mac', f'HonkSpine-{tag}-macOS-arm64.zip'),
                         ('win', f'HonkSpine-Setup-{tag[1:]}-x64.exe'),
                         ('portable', f'HonkSpine-Portable-{tag[1:]}-x64.exe')]:
        assert page.locator('#'+id).get_attribute('href').endswith('/download/' + tag + '/' + filename)
    page.keyboard.press('Escape')
    room_url = origin+'/#room='+room
    page.locator('#room-input').fill('HonkSpine 好友房 '+room+'\n'+room_url)
    page.locator('#room-input').press('Enter')
    expect(page.locator('#progress')).to_contain_text('1 / 2')
    expect(page.locator('#rows tr')).to_have_count(2)
    page.locator('[data-period="week"]').click()
    expect(page.locator('#board-time')).to_contain_text('-W')
    page.locator('#show-invite').click()
    assert page.locator('#entry').get_attribute('href') == 'honkspine://join/'+room+'?server='+quote(origin,safe='')
    export_card(page,'room',room_url)
    page.locator('#copy-card').click()
    assert page.evaluate('window.copied').endswith(room_url)
    page.locator('#copy-code').click()
    assert page.evaluate('window.copied') == room
    page.locator('#close').click()
    page.locator('#leave-board').click()
    expect(page.locator('#rows tr')).to_have_count(1)
    expect(page.locator('#room-tools')).to_be_hidden()
    report = origin+'/#report=20261214.285.952.3.1'
    page.goto(report,wait_until='networkidle')
    export_card(page,'report',report)
    expect(page.locator('#modal-title')).to_have_text('金冠队长')
    page.locator('#entry').click()
    page.locator('#start').click()
    for i in range(3):
        page.locator('#game-target[data-step="go"]').wait_for(timeout=4500)
        page.wait_for_timeout(125 + i * 31)
        if i == 1:
            # Switching from mouse to keyboard must work without clicking again.
            expect(page.locator('#game-target')).to_be_focused()
            page.keyboard.press('Space')
        else:
            page.locator('#game-target').click()
        expect(page.locator('.rounds .done')).to_have_count(i+1)
    page.locator('#copy-card').click()
    challenge = page.evaluate('window.copied').splitlines()[-1]
    assert page.url == challenge
    assert challenge.startswith(origin+'/#duel=') and 'report=' not in challenge
    assert all(0 < int(t) < 2000 for t in challenge.split('=')[-1].split('.'))
    export_card(page,'duel',challenge)
    page.close()
    mobile = start(390,844,True)
    mobile.goto(challenge,wait_until='networkidle')
    expect(mobile.locator('#modal-title')).to_contain_text('战书')
    mobile.locator('#start').tap()
    mobile.locator('#game-target').tap()
    expect(mobile.locator('.rounds .done')).to_contain_text('2000')
    for i in range(2):
        target = mobile.locator('#game-target[data-step="go"]')
        target.wait_for(timeout=4800)
        target.tap()
    expect(mobile.locator('#verdict')).to_contain_text('朋友')
    mobile.wait_for_timeout(350)
    preview(mobile, 'mobile-result.png')
    mobile.goto(origin+'/#preview=corner')
    expect(mobile.locator('[data-demo="corner"]')).to_have_attribute('aria-pressed', 'true')
    preview(mobile.locator('#modal'), 'demo-mobile.png')
    mobile.locator('[data-demo="full"]').tap()
    mobile.locator('#demo-recover').tap()
    mobile.locator('.demo a[href="#download"]').tap()
    expect(mobile.locator('#copy-download')).to_be_visible()
    mobile.goto(room_url,wait_until='networkidle')
    mobile.locator('#entry').tap()
    assert mobile.evaluate("window.copied").endswith(room_url)
    mobile.locator('#card-download').tap()
    expect(mobile.locator('#copy-download')).to_contain_text(room)
    mobile.locator('#close').tap()
    preview(mobile, 'phone.png')
    mobile.evaluate("""Object.defineProperty(navigator,'clipboard',{value:undefined})""")
    mobile.locator('[data-share-site]').first.tap()
    export_card(mobile,'play',origin+'/#play')
    mobile.locator('#card-download').tap()
    expect(mobile.locator('.stickers a')).to_have_count(6)
    for i in range(6):
        expect(mobile.locator('.stickers img').nth(i)).to_have_js_property('naturalWidth', 512)
    preview(mobile.locator('#modal'), 'stickers.png')
    with mobile.expect_download() as sticker:
        mobile.locator('.stickers a').first.tap()
    assert sticker.value.suggested_filename=='HonkSpine-stand.png'
    mobile.locator('#close').tap()
    mobile.locator('[data-share-site]').first.tap()
    mobile.locator('#copy-card').tap()
    expect(mobile.locator('#manual')).to_have_value('群里谁的手比鹅快？只在「坐直！」时点，三轮见分晓。手机打开就能玩，不用摄像头。\n'+origin+'/#play')
    mobile.close()
    for width in (320,375,390,412,540,741,768,900,1050,1280):
        page = start(width,720,width < 600)
        page.goto(room_url,wait_until='networkidle')
        assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'),width
        assert page.evaluate('document.querySelector("dialog").scrollWidth <= document.querySelector("dialog").clientWidth+1'),width
        page.locator('#close').click()
        assert page.locator('#modal').is_hidden()
        page.goto(origin+'/#preview=full')
        expect(page.locator('#demo-recover')).to_be_visible()
        assert page.evaluate('''() => {
          const screen = document.querySelector('.demo-screen').getBoundingClientRect();
          const alert = document.querySelector('.demo-alert').getBoundingClientRect();
          const popup = document.querySelector('dialog');
          return popup.scrollWidth <= popup.clientWidth + 1 && screen.bottom >= alert.bottom
            && screen.top <= alert.top && screen.right >= alert.right;
        }'''), width
        page.close()
    assert not errors,errors
    assert all(method == 'GET' and (url.startswith(origin+'/') or url.startswith('blob:')) for method,url in requests)
    print('✓ desktop + phone, 10 widths, room privacy, touch duel, clipboard fallback, no writes or third-party requests')


if __name__=='__main__':
    db = app.HonkDB(':memory:')
    room_code = make_room(db)
    server = ThreadingHTTPServer(('127.0.0.1', 0),app.make_handler(db))
    threading.Thread(target=server.serve_forever,daemon=True).start()
    try:
        with sync_playwright() as pw:
            b=pw.webkit.launch(headless=True) if WEBKIT else pw.chromium.launch(headless=True,channel='chrome')
            try:
                tests(b,'http://127.0.0.1:'+str(server.server_port),room_code)
            finally:
                b.close()
    finally:
        server.shutdown()
        server.server_close()
        db.close()
