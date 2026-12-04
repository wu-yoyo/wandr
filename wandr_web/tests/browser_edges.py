"""Presentation edge cases through the real browser and API."""
import os
import sys
import re
import time
from pathlib import Path
from playwright.sync_api import sync_playwright, expect
URL=sys.argv[1] if len(sys.argv)>1 else os.getenv('WANDR_URL','http://127.0.0.1:5050')
OUT=Path(__file__).resolve().parents[2]/'artifacts'/'browser-qa'
OUT.mkdir(parents=True,exist_ok=True)
with sync_playwright() as p:
    browser=p.chromium.launch(executable_path=os.getenv('CHROME_PATH','/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'),headless=True)
    context=browser.new_context(viewport={'width':1280,'height':900})
    page=context.new_page();page.set_default_timeout(12000)
    errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
    def click(label):
        expect(page.locator('body')).not_to_have_class(re.compile(r'.*\bbusy\b.*'))
        scope=page.get_by_role('dialog') if page.locator('dialog[open]').count() else page
        scope.get_by_role('button',name=label,exact=True).click()
    def close():page.get_by_role('dialog').get_by_role('button',name='Close',exact=True).click()
    def tab(label):page.locator('.sidebar').get_by_role('button',name=label,exact=True).click()
    try:
        page.goto(URL);click('Start your journey')
        username='browser_'+str(time.time_ns())[-14:]
        page.get_by_label('Your name',exact=True).fill('Browser Traveler')
        page.get_by_label('Username',exact=True).fill(username)
        page.get_by_label('Password',exact=True).fill('browser-test-password')
        click('Create account');expect(page.locator('.sidebar')).to_be_visible()
        tab('My Places');expect(page.locator('#main')).to_contain_text('Your story is just getting started')
        click('Settings');click('Sign out');expect(page.get_by_role('button',name='Sign in',exact=True)).to_be_visible()
        click('Sign in');page.get_by_label('Username',exact=True).fill(username);page.get_by_label('Password',exact=True).fill('wrong-password');click('Sign in')
        expect(page.locator('#sheet-error')).to_contain_text('incorrect')
        page.get_by_label('Password',exact=True).fill('browser-test-password');click('Sign in')
        expect(page.locator('.sidebar')).to_be_visible()
        print('PASS: real registration, empty state, sign-out, wrong-password recovery, sign-in',flush=True)
        # Search failures surface a retry button and retain the app session.
        page.route('**/destinations?**',lambda route:route.abort())
        page.get_by_role('searchbox',name='Search destinations').fill('unlikely-name')
        expect(page.get_by_role('button',name='Try again')).to_be_visible()
        page.unroute('**/destinations?**');click('Try again')
        expect(page.locator('#results')).to_contain_text('A little further afield?')
        click('Explore the world');expect(page.locator('#results .place-open')).to_have_count(30)
        # Logout and enter a populated demo for collection discovery.
        click('Settings');click('Sign out');click('Explore the demo')
        expect(page.locator('#results .place-open').first).to_be_visible()
        page.get_by_label('Jump to an area').select_option('greater-ithaca')
        click('Following');expect(page.locator('#results .place-open')).to_have_count(4)
        page.locator('#category').select_option('city');expect(page.locator('#results')).to_contain_text('A little further afield?')
        tab('Jacket');page.get_by_role('button',name='View patch collection',exact=False).click()
        page.locator('#patch-series').select_option('greater-ithaca')
        page.get_by_role('button',name='A Little More Curious',exact=False).click()
        click('Browse qualifying places')
        expect(page.locator('#results .place-open')).to_have_count(4)
        expect(page.locator('#results')).to_contain_text('Museum of the Earth')
        tab('Jacket');page.get_by_role('button',name='View patch collection',exact=False).click()
        page.locator('#patch-series').select_option('alphabet')
        page.locator('.patch-card').first.click()
        expect(page.locator('.check-row')).to_have_count(11)
        page.locator('.check-row').filter(has_text='Albania').click()
        expect(page.locator('#results .place-open').first).to_be_visible()
        expect(page.locator('#result-info')).not_to_have_text(re.compile(r'^0 destinations.*'))
        print('PASS: search error/retry, empty results, following filters, qualifying collections, country checklists',flush=True)
        # Verify GPS is never called, and canceling the editor never writes.
        page.add_init_script("navigator.geolocation.getCurrentPosition=()=>{throw Error('Unexpected location request')};navigator.geolocation.watchPosition=()=>{throw Error('Unexpected location request')};")
        tab('Explore');page.get_by_label('Jump to an area').select_option('greater-ithaca')
        page.get_by_role('searchbox',name='Search destinations').fill('Cornell Botanic Gardens')
        expect(page.locator('#results .place-open')).to_have_count(1)
        page.locator('#results .place-open').click();click('Log a past visit')
        page.get_by_role('button',name='Liked it',exact=True).click()
        page.get_by_placeholder('What stood out about this place?').fill('x'*281)
        expect(page.get_by_role('button',name='Continue to ranking')).to_be_disabled()
        page.get_by_placeholder('What stood out about this place?').fill('A private little garden memory')
        click('Continue to ranking');close()
        tab('My Places');expect(page.locator('#main')).to_contain_text('5 memories and counting')
        # Map network loss does not break lists or check-in navigation.
        page.route('**/tile.openstreetmap.org/**',lambda route:route.abort())
        page.set_viewport_size({'width':390,'height':844})
        page.locator('.mobile-nav').get_by_role('button',name='Explore',exact=True).click();page.get_by_label('Jump to an area').select_option('nyc')
        expect(page.locator('#map-status')).to_contain_text('internet connection')
        click('List');expect(page.locator('#results .place-open')).to_have_count(30)
        assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
        page.screenshot(path=str(OUT/'11-mobile-viewport.png'))
        page.locator('.mobile-nav').get_by_role('button',name='Jacket',exact=True).click()
        page.wait_for_timeout(250)
        page.screenshot(path=str(OUT/'12-jacket-viewport.png'))
        click('Settings');click('Start a fresh demo');click('Start fresh demo')
        expect(page.get_by_role('heading',name='Explore',exact=True)).to_be_visible()
        print('PASS: review limit, cancel without writes, offline map fallback, fresh-demo reset',flush=True)
        assert not errors,errors
        print('ALL EDGE CHECKS PASSED',flush=True)
    except Exception:
        print(page.locator('body').inner_text()[-3500:],flush=True)
        page.screenshot(path=str(OUT/'edge-failure.png'))
        raise
    finally:browser.close()
