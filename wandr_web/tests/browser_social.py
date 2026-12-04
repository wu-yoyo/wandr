"""Three real browser accounts exercise public rankings, interactions, and inboxes."""
import os
import sys
import time
import re
import json
from pathlib import Path
from playwright.sync_api import sync_playwright,expect
URL=sys.argv[1] if len(sys.argv)>1 else os.getenv('WANDR_URL','http://127.0.0.1:5050')
OUT=Path(__file__).resolve().parents[2]/'artifacts'/'browser-qa';OUT.mkdir(parents=True,exist_ok=True)
with sync_playwright() as p:
    browser=p.chromium.launch(executable_path=os.getenv('CHROME_PATH','/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'),headless=True)
    errors=[];accounts={};tag=str(time.time_ns())[-12:]
    def ready(page):expect(page.locator('body')).not_to_have_class(re.compile(r'.*\bbusy\b.*'))
    def click(page,label):
        ready(page)
        scope=page.get_by_role('dialog') if page.locator('dialog[open]').count() else page
        scope.get_by_role('button',name=label,exact=True).click()
    def tab(page,label):
        ready(page);page.locator('.sidebar').get_by_role('button',name=label,exact=True).click()
    def focus(page):page.bring_to_front();page.evaluate("window.dispatchEvent(new Event('focus'))")
    try:
        for role,name in [('author','Test Author'),('follower','Test Follower'),('reader','Test Reader')]:
            context=browser.new_context(viewport={'width':1440,'height':1000})
            username=f'soc_{role}_{tag}'
            auth=context.request.post(URL+'/auth/register',data={'username':username,'display_name':name,'password':'social-test-password'}).json()
            context.add_init_script('localStorage.setItem("wandr.token",'+json.dumps(auth['token'])+');localStorage.setItem("wandr.demo","false");')
            page=context.new_page();page.set_default_timeout(20000);page.on('pageerror',lambda e:errors.append(str(e)))
            accounts[role]={'context':context,'page':page,'auth':auth,'username':username,'headers':{'Authorization':'Bearer '+auth['token']}}
            page.goto(URL);expect(page.locator('#results .place-open').first).to_be_visible()
        a,b,c=[accounts[k]['page'] for k in ('author','follower','reader')]
        follower=accounts['follower'];author=accounts['author'];reader=accounts['reader']
        follower['context'].request.put(URL+f"/following/{author['auth']['user']['id']}",headers=follower['headers'])
        # A visit must get a rating/rank; Public is the default for new visits.
        a.get_by_role('searchbox',name='Search destinations').fill('Ithaca Falls')
        expect(a.locator('#results .place-open')).to_have_count(1);a.locator('#results .place-open').click()
        click(a,'Check in & rate');expect(a.get_by_role('button',name='Continue to ranking')).to_be_disabled()
        expect(a.get_by_role('radio',name='Public',exact=False)).to_be_checked()
        click(a,'Liked it');a.get_by_placeholder('What stood out about this place?').fill('A public memory for everyone to discover.')
        click(a,'Continue to ranking');click(a,'Save visit & rating')
        expect(a.get_by_role('heading',name='A new memory')).to_be_visible();click(a,'Done');click(a,'Close')
        tab(a,'My Places');expect(a.locator('#places-content .rank-number')).to_have_text('1');expect(a.locator('#places-content .score-badge')).to_have_text('8.4')
        click(a,'Ranked');expect(a.locator('#places-content .score-badge')).to_have_text('8.4')
        state=author['context'].request.get(URL+'/sync',headers=author['headers']).json();visit=state['visits'][0];post_id=visit['post_id'];place_id=visit['destination_id']
        print('PASS: mandatory rank, Public default, and score visible in both My Places views',flush=True)
        # A non-follower can discover, like, and comment on the public post.
        tab(c,'Activity');card=c.locator(f'.feed-card[data-post-id="{post_id}"]');expect(card).to_be_visible()
        card.get_by_role('button',name='Like post',exact=True).click();expect(card.get_by_role('button',name='Unlike post',exact=True)).to_have_attribute('aria-pressed','true')
        card.get_by_role('button',name='Comments on post',exact=True).click()
        text='Love this place! <img src=x onerror=alert(1)>'
        c.get_by_placeholder('Add to the conversation…').fill(text);click(c,'Post comment')
        expect(c.locator('.comments')).to_contain_text(text);expect(c.locator('.comments img')).to_have_count(0)
        c.screenshot(path=str(OUT/'social-public-comments.png'))
        click(c,'Share post');c.get_by_role('searchbox',name='Find a recipient').fill(follower['username'])
        expect(c.locator('#share-results .place-row')).to_have_count(1);click(c,'Send');expect(c.get_by_role('button',name='Sent',exact=True)).to_be_visible()
        print('PASS: non-follower public feed, like, safely rendered comment, direct share',flush=True)
        # Notification dot updates without reload; clicking marks only that event read.
        focus(b);expect(b.locator('.notification-bell .notification-dot')).to_be_visible(timeout=20000)
        b.locator('[data-action=notifications]').click();expect(b.locator('.notification-row')).to_have_count(2)
        expect(b.locator('.notification-list')).to_contain_text('ranked');expect(b.locator('.notification-list')).to_contain_text('shared a post')
        b.screenshot(path=str(OUT/'social-notifications.png'))
        b.locator('.notification-row').filter(has_text='shared a post').click();expect(b.get_by_role('heading',name='A shared memory')).to_be_visible()
        expect(b.locator('.comments')).to_contain_text(text)
        click(b,'Close');b.locator('[data-action=notifications]').click();expect(b.locator('.notification-row.unread')).to_have_count(1)
        click(b,'Mark all as read');expect(b.locator('.notification-row.unread')).to_have_count(0);click(b,'Close')
        expect(b.locator('.notification-bell .notification-dot')).to_have_count(0)
        b.reload();expect(b.locator('.sidebar')).to_be_visible();expect(b.locator('.notification-bell .notification-dot')).to_have_count(0)
        focus(a);expect(a.locator('.notification-bell .notification-dot')).to_be_visible(timeout=20000)
        a.locator('[data-action=notifications]').click();expect(a.locator('.notification-list')).to_contain_text('liked your visit');expect(a.locator('.notification-list')).to_contain_text('commented on your visit')
        print('PASS: ranking, like, comment and share notifications; unread dot and persisted read state',flush=True)
        # Shared URL works after authentication, including access to the comments.
        c.goto(URL+f'/?post={post_id}');expect(c.get_by_role('heading',name='A shared memory')).to_be_visible();expect(c.locator('.comments')).to_contain_text(text)
        # Re-rank creates a new notification and recalculates the actual shared score.
        author['context'].request.put(URL+f'/visits/{place_id}',headers=author['headers'],data={'mode':'edit','sentiment':'neutral','expected_order':[],'rank_position':1,'notes':'Now rated Mid','audience':'public','visited_at':visit['visited_at']})
        tab(b,'Activity');click(b,'Refresh feed');expect(b.locator(f'.feed-card[data-post-id="{post_id}"] .score-badge')).to_have_text('5.0')
        focus(b);expect(b.locator('.notification-bell .notification-dot')).to_be_visible(timeout=20000)
        # Switching to Only me removes feed/detail/comment/share access, even by old links.
        author['context'].request.put(URL+f'/visits/{place_id}',headers=author['headers'],data={'mode':'edit','sentiment':'neutral','expected_order':[],'rank_position':1,'notes':'Private now','audience':'private','visited_at':visit['visited_at']})
        click(b,'Refresh feed');expect(b.locator(f'.feed-card[data-post-id="{post_id}"]')).to_have_count(0)
        c.goto(URL+f'/?post={post_id}');expect(c.locator('#sheet-error')).to_contain_text('no longer shared')
        print('PASS: deep-link sharing, score update after reranking, and private-post access revocation',flush=True)
        a.set_viewport_size({'width':390,'height':844});click(a,'Close')
        a.locator('.mobile-nav').get_by_role('button',name='My Places',exact=True).click();click(a,'Ranked')
        assert a.evaluate('document.documentElement.scrollWidth<=innerWidth')
        a.screenshot(path=str(OUT/'social-mobile-rankings.png'))
        assert not errors,errors
        print('ALL SOCIAL BROWSER CHECKS PASSED',flush=True)
    except Exception:
        for role,account in accounts.items():account['page'].screenshot(path=str(OUT/f'social-failure-{role}.png'))
        print('JS errors:',errors,flush=True)
        raise
    finally:browser.close()
