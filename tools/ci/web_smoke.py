"""Exercise the actual downloadable ZIP. No system clipboard reads or writes."""
from functools import partial
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from zipfile import ZipFile
import os
import re
import sys


def annotate(kind, error, trace):
    # Only the isolated release check runs here; inputs are public project text.
    summary = ' '.join(str(error).split())[:1200].replace('%','%25')
    print(f'::error::{kind.__name__}: {summary}', flush=True)
    sys.__excepthook__(kind,error,trace)


sys.excepthook = annotate
from playwright.sync_api import sync_playwright, expect

root = Path(__file__).resolve().parents[2]
screens = root / 'apps/clipvault/build/captures'
screens.mkdir(exist_ok=True, parents=True)


def enable(page):
    page.goto(base, wait_until='networkidle')
    trigger=page.locator('flt-semantics-placeholder').first
    trigger.or_(page.get_by_role('button', name='Write a clip')).first.wait_for(state='attached', timeout=30000)
    if trigger.count(): trigger.evaluate('(e) => e.click()')
    expect(page.get_by_role('button', name='Write a clip')).to_be_visible(timeout=20000)


def add(page, value):
    page.get_by_role('button', name=re.compile('^(Write a clip|New clip)$')).first.click()
    field = page.get_by_role('textbox',name=re.compile('^Text')).last
    page.wait_for_timeout(600)
    field.click()
    page.wait_for_timeout(400)
    page.keyboard.insert_text(value)
    page.wait_for_timeout(450)
    page.get_by_role('button',name='Save',exact=True).click()
    expect(page.get_by_role('dialog')).to_have_count(0)
    page.wait_for_timeout(550)
    expect(page.get_by_role('banner',name=value[:24]).first).to_be_visible()


with TemporaryDirectory() as directory, sync_playwright() as pw:
    with ZipFile(root / 'dist/ClipVault-web.zip') as archive:
        archive.extractall(directory)
    server = ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=directory))
    base = 'http://127.0.0.1:%d/' % server.server_port
    Thread(target=server.serve_forever,daemon=True).start()
    kwargs = {'channel':'msedge'} if os.name=='nt' else {}
    browser = pw.chromium.launch(headless=True, args=['--use-gl=angle','--use-angle=swiftshader'], **kwargs)
    errors=[]
    for width,height,scheme in [(1300,820,'dark'),(375,760,'light')]:
        page=browser.new_page(viewport=dict(width=width,height=height),color_scheme=scheme)
        page.on('pageerror',lambda error: errors.append(str(error)))
        page.on('response',lambda response: errors.append(response.url) if response.status>=400 else None)
        page.route('**/*',lambda route:route.continue_() if route.request.url.startswith(base) else route.abort())
        enable(page)
        page.wait_for_timeout(600)
        page.screenshot(path=screens/f'{width}-empty.png')
        if width>600:
            add(page,'https://github.com/Safalbhurtel/ClipVault')
            add(page,'dart server/relay.dart')
            add(page,'#1859DA')
            add(page,'Run a self-hosted relay. Use the same wss:// address on both devices.')
            page.wait_for_timeout(600)
            page.screenshot(path=screens/'workspace.png')
            search=page.get_by_role('textbox',name=re.compile('Search')).first
            search.click()
            page.wait_for_timeout(400)
            page.keyboard.insert_text('type:link')
            expect(page.get_by_role('banner',name='#1859DA')).to_have_count(0)
            expect(page.get_by_role('banner',name='github.com').first).to_be_visible()
            page.goto('about:blank')
            enable(page)
            expect(page.get_by_role('banner',name='#1859DA')).to_have_count(0)
        page.close()
    browser.close()
    server.shutdown()
    if errors: raise RuntimeError(errors)
    print('Verified packaged web: local-only launch, editor, filters, reload and mobile layout.')
