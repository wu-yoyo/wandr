"""Map navigation must discover all viewport destinations, not just list page one."""
import os
import sys
import re
from pathlib import Path
from urllib.parse import urlparse,parse_qs
from playwright.sync_api import sync_playwright,expect
URL=sys.argv[1] if len(sys.argv)>1 else os.getenv('WANDR_URL','http://127.0.0.1:5050')
OUT=Path(__file__).resolve().parents[2]/'artifacts'/'browser-qa'
OUT.mkdir(parents=True,exist_ok=True)
with sync_playwright() as p:
    browser=p.chromium.launch(executable_path=os.getenv('CHROME_PATH','/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'),headless=True)
    page=browser.new_page(viewport={'width':1440,'height':1000})
    page.set_default_timeout(15000)
    errors=[];requests=[]
    page.on('pageerror',lambda e:errors.append(str(e)))
    page.on('request',lambda r:requests.append(r.url) if 'map=true' in r.url else None)
    def settle():
        expect(page.locator('#map-count')).to_contain_text('on map')
        expect(page.locator('#result-info')).not_to_contain_text('Finding')
    def count():
        settle()
        return int(page.locator('#map-count').inner_text().split(' on map')[0].replace(',',''))
    def represented():return page.locator('#map [data-count]').evaluate_all('(els)=>els.reduce((n,e)=>n+Number(e.dataset.count),0)')
    try:
        page.goto(URL);page.get_by_role('button',name='Explore the demo',exact=True).click();settle()
        initial=count();assert initial>0
        assert represented()==initial
        for _ in range(4):page.get_by_role('button',name='Zoom out',exact=True).click()
        page.wait_for_timeout(300);settle()
        expanded=count();assert expanded>initial,(expanded,initial)
        assert represented()==expanded
        assert all('region=' not in u for u in requests)
        print(f'PASS: zooming out discovers {expanded} destinations vs {initial} initially; no region lock',flush=True)
        page.get_by_role('button',name='World view',exact=True).click();settle()
        expect(page.locator('#map-count')).to_contain_text('11,992 on map')
        assert represented()==11992
        assert page.locator('#map [data-count]').count()<=500
        assert page.locator('#results .place-open').count()==30
        pins=represented();page.get_by_role('button',name='Load more places',exact=True).click()
        expect(page.locator('#results .place-open')).to_have_count(60)
        assert represented()==pins
        page.screenshot(path=str(OUT/'map-world.png'))
        print('PASS: world view represents all 11,992 destinations, independently of the paginated list',flush=True)
        page.locator('.map-cluster').first.click();page.wait_for_timeout(300);settle()
        assert count()<11992
        before=requests[-1]
        box=page.locator('#map').bounding_box();x=box['x']+box['width']/2;y=box['y']+box['height']/2
        page.mouse.move(x,y);page.mouse.down();page.mouse.move(x+160,y+65,steps=10);page.mouse.up()
        page.wait_for_timeout(400);settle()
        assert requests[-1]!=before
        assert represented()==count()
        print('PASS: clusters zoom into destinations; dragging reloads the visible area',flush=True)
        page.get_by_role('searchbox',name='Search destinations').fill('Tokyo')
        expect(page.locator('#results .place-open').first).to_contain_text('Tokyo');settle()
        page.get_by_role('button',name='Clear search',exact=True).click();settle()
        assert count()>0
        bbox=parse_qs(urlparse(requests[-1]).query)['bbox'][0]
        assert 130<float(bbox.split(',')[0])<150,bbox
        page.get_by_role('button',name='List',exact=True).click()
        expect(page.locator('#results .place-open').first).to_be_visible()
        page.get_by_role('button',name='Map',exact=True).click();settle()
        bbox2=parse_qs(urlparse(requests[-1]).query)['bbox'][0]
        assert bbox==bbox2,(bbox,bbox2)
        page.get_by_label('Destination category').select_option('point_of_interest');settle()
        expect(page.locator('#map-count')).to_contain_text('0 cities')
        page.screenshot(path=str(OUT/'map-tokyo.png'))
        print('PASS: worldwide search recenters to Tokyo, clearing search browses that area, filters and camera survive Map/List',flush=True)
        page.get_by_label('Destination category').select_option('')
        page.set_viewport_size({'width':390,'height':844})
        page.get_by_role('button',name='World view',exact=True).click();settle()
        expect(page.locator('#map-count')).to_contain_text('11,992 on map')
        assert represented()==11992
        assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
        page.screenshot(path=str(OUT/'map-mobile.png'))
        assert not errors,errors
        print('PASS: mobile world map also represents the entire catalog; no JavaScript errors',flush=True)
    except Exception:
        page.screenshot(path=str(OUT/'map-failure.png'))
        print(page.locator('body').inner_text()[-3000:],flush=True)
        print('JS errors:',errors,flush=True)
        raise
    finally:browser.close()
