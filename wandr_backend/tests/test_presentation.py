import tempfile
import unittest
from datetime import date
from pathlib import Path
from sqlalchemy import text
from app import create_app
from db import db, User, Destination, Visit, Badge, UserBadge, Follow
from catalog.importer import load_snapshot, import_snapshot


class PresentationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.TemporaryDirectory()
        cls.database = f"sqlite:///{cls.directory.name}/presentation.db"
        cls.app = create_app({'TESTING':True,'SQLALCHEMY_DATABASE_URI':cls.database,'PRESENTATION_MODE':True})
        with cls.app.app_context():
            countries, places, definitions = load_snapshot()
            import_snapshot(countries, places, definitions)
            db.session.commit()

    @classmethod
    def tearDownClass(cls):
        with cls.app.app_context():
            db.session.remove(); db.engine.dispose()
        cls.directory.cleanup()

    def setUp(self):
        self.client = self.app.test_client()

    def start(self):
        response=self.client.post('/demo/start')
        self.assertEqual(response.status_code,201,response.json)
        return {'Authorization':'Bearer '+response.json['token']}, response.json['user']['id']

    def test_browser_shell_assets_and_production_demo_gate(self):
        with self.client.get('/') as response:
            self.assertEqual(response.status_code,200)
            self.assertIn(b'Wandr',response.data)
        for path in ('app.js','style.css','mark.svg','vendor/leaflet.js','vendor/leaflet.css'):
            with self.client.get('/assets/'+path) as response:
                self.assertEqual(response.status_code,200)
        self.assertEqual(self.client.get('/health').json['status'],'ok')
        normal=create_app({'TESTING':True,'SQLALCHEMY_DATABASE_URI':'sqlite://'})
        with normal.test_client() as client:
            self.assertFalse(client.get('/app-config').json['demo_enabled'])
            self.assertEqual(client.post('/demo/start').status_code,404)
        with normal.app_context(): db.session.remove(); db.engine.dispose()

    def test_demo_accounts_are_isolated_with_real_rankings_and_private_visits_hidden(self):
        headers, one=self.start(); other, two=self.start()
        self.assertNotEqual(one,two)
        state=self.client.get('/sync',headers=headers).json
        self.assertEqual(len(state['visits']),5)
        self.assertEqual(len(state['activity']),6)
        self.assertEqual(len(state['patches']),100)
        self.assertEqual(state['catalog']['total'],11992)
        self.assertFalse(any(v['audience']=='private' for v in state['activity']))
        visited=state['visits'][0]['destination_id']
        self.assertEqual(self.client.delete(f'/visits/{visited}',headers=headers).status_code,204)
        self.assertEqual(len(self.client.get('/sync',headers=other).json['visits']),5)
        self.assertEqual(len(self.client.get('/sync',headers=headers).json['visits']),4)

    def test_qualifying_destinations_match_filters_sets_countries_and_secrets(self):
        headers,_=self.start()
        rows=self.client.get('/sync',headers=headers).json['patches']
        by_code={b['code']:b for b in rows}
        gorge=by_code['ithaca_gorge_quad']
        detail=self.client.get(f"/patches/{gorge['id']}",headers=headers).json
        eligible=self.client.get(f"/patches/{gorge['id']}/destinations",headers=headers).json
        self.assertEqual(eligible['total'],4)
        self.assertEqual({d['id'] for d in detail['destinations']},{d['id'] for d in eligible['destinations']})
        museum=by_code['ithaca_museum_duo']
        eligible=self.client.get(f"/patches/{museum['id']}/destinations",headers=headers).json
        self.assertGreaterEqual(eligible['total'],2)
        self.assertTrue(all(d['subtype']=='museum' and 'greater-ithaca' in d['regions'] for d in eligible['destinations']))
        alphabet=next(b for b in rows if b['rule_type']=='country_set')
        detail=self.client.get(f"/patches/{alphabet['id']}",headers=headers).json
        country_codes={c['code'] for c in detail['countries']}
        eligible=self.client.get(f"/patches/{alphabet['id']}/destinations",headers=headers).json
        self.assertTrue(all(d['country_code'] in country_codes for d in eligible['destinations']))
        secret=next(b for b in rows if b['locked'])
        self.assertEqual(self.client.get(f"/patches/{secret['id']}/destinations",headers=headers).status_code,404)
        self.assertEqual(self.client.get(f"/patches/{gorge['id']}/destinations").status_code,401)

    def test_following_catalog_is_paginated_and_excludes_private_visits(self):
        headers,_=self.start()
        all_rows=self.client.get('/following/destinations',headers=headers).json
        self.assertEqual(all_rows['total'],6)
        self.assertNotIn('Ithaca Falls',[d['name'] for d in all_rows['destinations']])
        first=self.client.get('/following/destinations?per_page=2',headers=headers).json
        second=self.client.get('/following/destinations?per_page=2&page=2',headers=headers).json
        self.assertTrue(first['has_more'])
        self.assertFalse(set(d['id'] for d in first['destinations'])&set(d['id'] for d in second['destinations']))
        rows=self.client.get('/sync',headers=headers).json['patches']
        gorge=next(p for p in rows if p['code']=='ithaca_gorge_quad')
        result=self.client.get(f"/patches/{gorge['id']}/destinations?following=true",headers=headers).json
        self.assertEqual([d['name'] for d in result['destinations']],['Taughannock Falls State Park'])
        result=self.client.get(f"/patches/{gorge['id']}/destinations?following=true&map=true&zoom=1",headers=headers).json
        self.assertEqual(result['map']['total'],1)
        result=self.client.get('/following/destinations?map=true&zoom=1&per_page=1',headers=headers).json
        self.assertEqual(sum(f['count'] for f in result['map']['features']),6)


class VisitPolicyMigrationTests(unittest.TestCase):
    def test_existing_rated_history_backfills_once_and_preserves_earned_awards(self):
        with tempfile.TemporaryDirectory() as directory:
            config={'TESTING':True,'SQLALCHEMY_DATABASE_URI':f'sqlite:///{directory}/legacy.db'}
            app=create_app(config)
            with app.app_context():
                db.session.add(User(id=1,username='legacy',display_name='Legacy'))
                db.session.add(Destination(id=1,name='A place',category='city',latitude=1,longitude=1))
                db.session.add(Badge(id=1,code='one',name='One',rule_type='total_visits',target_count=1))
                db.session.flush()
                db.session.add(Visit(user_id=1,destination_id=1,sentiment='good',rank_position=1,audience='private',visited_at=date.today(),verified_checkin=False))
                db.session.execute(text('DELETE FROM wandr_migrations'))
                db.session.commit(); db.session.remove(); db.engine.dispose()
            for _ in range(2):
                upgraded=create_app(config)
                with upgraded.app_context():
                    self.assertEqual(UserBadge.query.count(),1)
                    self.assertEqual(Visit.query.count(),1)
                    self.assertFalse(Visit.query.one().verified_checkin)
                    db.session.remove(); db.engine.dispose()
