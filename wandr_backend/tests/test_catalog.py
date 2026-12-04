import copy
import json
import sys
import unittest
from pathlib import Path
from datetime import date
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app import create_app
from db import db, Destination, DestinationRegion, Country, User, Visit, Badge, UserBadge
from patches import validate_rule, patch_progress, award_patches
from catalog.importer import validate_places, import_snapshot
from catalog.importer import load_snapshot
from patches import progress_for
from types import SimpleNamespace


class CatalogTests(unittest.TestCase):
    def setUp(self):
        self.app = create_app({"TESTING": True, "SQLALCHEMY_DATABASE_URI": "sqlite://"})
        self.context = self.app.app_context(); self.context.push()
        self.client = self.app.test_client()
        auth = self.client.post("/auth/register", json={"username":"traveler", "display_name":"Traveler", "password":"test-password"}).json
        self.headers = {"Authorization":"Bearer " + auth["token"]}; self.user_id = auth["user"]["id"]
        self.countries = {"US":{"code":"US","name":"United States","continent":"NA"},"FR":{"code":"FR","name":"France","continent":"EU"},"JP":{"code":"JP","name":"Japan","continent":"AS"}}
        for c in self.countries.values(): db.session.add(Country(**c))
        for i, code, lat, lon, name in [(1,"US",42.45,-76.49,"Ithaca Garden"),(2,"US",40.7,-74,"New York Museum"),(3,"FR",48.85,2.3,"Musée d’Orsay"),(4,"JP",35,139,"Tokyo Garden")]:
            row = Destination(id=i,name=name,category="point_of_interest",subtype="garden" if i in (1,4) else "museum",country_code=code,country=self.countries[code]["name"],latitude=lat,longitude=lon,
                external_source="wikidata", external_id=f"Q{i}",prominence=i,search_name="musee dorsay" if i==3 else name.lower())
            if i==1:row.regions.append(DestinationRegion(region_key="greater-ithaca"))
            if i==2:row.regions.append(DestinationRegion(region_key="nyc"))
            db.session.add(row)
        db.session.commit()

    def tearDown(self):
        db.session.remove();db.drop_all();db.engine.dispose();self.context.pop()

    def visit(self, destination_id, verified=True):
        row=Visit(user_id=self.user_id,destination_id=destination_id,sentiment="good",rank_position=destination_id,verified_checkin=verified,audience="private",visited_at=date.today())
        db.session.add(row);db.session.flush()
        return row

    def badge(self, code, rule_type, rule, target, **extra):
        row=Badge(code=code,name=code,description="A collection",rule_type=rule_type,rule_config=rule,target_count=target,**extra)
        db.session.add(row);db.session.flush();return row

    def test_search_regions_country_bbox_and_stable_pagination(self):
        result=self.client.get('/destinations?q=musee').json
        self.assertEqual([d['id'] for d in result['destinations']],[3])
        self.assertEqual(self.client.get('/destinations?region=greater-ithaca').json['total'],1)
        self.assertEqual(self.client.get('/destinations?country=US').json['total'],2)
        self.assertEqual(self.client.get('/destinations?bbox=-77,42,-76,43').json['total'],1)
        first=self.client.get('/destinations?per_page=2').json;second=self.client.get('/destinations?per_page=2&page=2').json
        self.assertEqual([d['id'] for d in first['destinations']],[4,3])
        self.assertEqual([d['id'] for d in second['destinations']],[2,1])
        self.assertTrue(first['has_more']);self.assertFalse(second['has_more'])
        self.assertEqual(first['attribution'][0]['license'],'CC-BY-4.0')

    def test_bad_filters_and_antimeridian(self):
        for query in ['bbox=1,2','bbox=nan,2,3,4','bbox=0,40,20,10','bbox=181,0,2,4','category=country','sort=popular','country=UnitedStates','page=0']:
            self.assertEqual(self.client.get('/destinations?'+query).status_code,400,query)
        db.session.add(Destination(name="Across date line",category="city",country="Fiji",latitude=0,longitude=-179))
        db.session.commit()
        self.assertEqual(self.client.get('/destinations?bbox=170,-10,-170,10').json['total'],1)
        self.assertEqual(self.client.get('/destinations?per_page=50000').json['per_page'],100)

    def test_sync_is_bounded_but_keeps_referenced_places(self):
        for i in range(5,310): db.session.add(Destination(id=i,name=f"City {i}",category="city",country="United States",latitude=0,longitude=0,prominence=0))
        self.visit(309);db.session.commit()
        result=self.client.get('/sync',headers=self.headers).json
        self.assertLessEqual(len(result['destinations']),201)
        self.assertIn(309,[d['id'] for d in result['destinations']])
        self.assertTrue(result['catalog']['has_more'])
        self.assertEqual(result['catalog']['total'],309)

    def test_map_represents_all_matches_independently_of_list_pagination(self):
        first = self.client.get('/destinations?map=true&zoom=1&per_page=1').json
        second = self.client.get('/destinations?map=true&zoom=1&per_page=1&page=2').json
        self.assertEqual(len(first['destinations']), 1)
        self.assertEqual(first['map'], second['map'])
        self.assertEqual(sum(f['count'] for f in first['map']['features']), 4)
        self.assertEqual(first['map']['places'], 4)
        self.assertEqual(first['map']['cities'], 0)

    def test_map_zoom_splits_clusters_and_viewport_filters_points(self):
        db.session.add(Destination(name='Nearby trail',category='point_of_interest',country='United States',
            latitude=42.46,longitude=-76.48))
        db.session.commit()
        query='/destinations?map=true&bbox=-77,42,-76,43&zoom='
        overview=self.client.get(query+'5').json['map']
        detail=self.client.get(query+'18').json['map']
        self.assertEqual(overview['total'], 2)
        self.assertEqual(sum(f['count'] for f in overview['features']), 2)
        self.assertEqual(len(overview['features']), 1)
        self.assertEqual(len(detail['features']), 2)
        self.assertTrue(all(f['type']=='destination' for f in detail['features']))
        empty=self.client.get('/destinations?map=true&zoom=8&bbox=0,0,1,1').json['map']
        self.assertEqual(empty['features'], [])
        self.assertIsNone(empty['bounds'])

    def test_map_filters_and_validation_share_the_list_contract(self):
        result=self.client.get('/destinations?map=true&zoom=3&country=FR&q=musee').json
        self.assertEqual(result['map']['total'],result['total'])
        self.assertEqual(result['map']['features'][0]['id'],3)
        for zoom in ('', 'nan', '1.5', '-1', '21'):
            self.assertEqual(self.client.get('/destinations?map=true&zoom='+zoom).status_code,400)

    def test_map_handles_dateline_and_poles_without_losing_points(self):
        for lat,lon in ((0,179.9),(0,-179.9),(90,180),(-90,-180)):
            db.session.add(Destination(name='Edge',category='city',latitude=lat,longitude=lon))
        db.session.commit()
        result=self.client.get('/destinations?map=true&zoom=2&bbox=170,-90,-170,90').json['map']
        self.assertEqual(result['total'],4)
        self.assertEqual(sum(f['count'] for f in result['features']),4)
        self.assertGreaterEqual(result['bounds'][0],170)
        self.assertLessEqual(result['bounds'][2],190)
        self.assertEqual(result['cities'],4)

    def test_map_output_is_bounded_without_silently_dropping_destinations(self):
        for i in range(600):
            db.session.add(Destination(name=f'Point {i}',category='city',latitude=-70+(i//30)*7,longitude=-175+(i%30)*12))
        db.session.commit()
        result=self.client.get('/destinations?map=true&zoom=18&per_page=1').json
        self.assertEqual(result['map']['total'],604)
        self.assertEqual(sum(f['count'] for f in result['map']['features']),604)
        self.assertLessEqual(len(result['map']['features']),500)

    def test_destination_set_and_private_rated_visits_count_once(self):
        self.badge('two_places','destination_set',{'members':['wikidata:Q1','wikidata:Q2']},2)
        one=self.visit(1);self.visit(2,verified=False);db.session.commit()
        self.assertEqual(patch_progress(self.user_id)[0]['progress'],2)
        # Metadata edits do not add another contribution from the same destination.
        one.notes='Edited review';db.session.commit()
        self.assertEqual(patch_progress(self.user_id)[0]['progress'],2)
        two=Visit.query.filter_by(destination_id=2).one();self.assertFalse(two.verified_checkin)
        award_patches(self.user_id);db.session.commit()
        self.assertTrue(patch_progress(self.user_id)[0]['awarded'])
        # Adding a new catalog place never changes frozen membership or target.
        self.assertEqual(patch_progress(self.user_id,True)[0]['requirements']['members'],['wikidata:Q1','wikidata:Q2'])

    def test_country_sets_require_distinct_countries_not_visits(self):
        self.badge('countries','country_set',{'members':['US','FR']},2)
        self.visit(1);self.visit(2);db.session.commit()
        self.assertEqual(patch_progress(self.user_id)[0]['progress'],1)
        self.visit(3);db.session.flush();award_patches(self.user_id);db.session.commit()
        entry=patch_progress(self.user_id,True)[0]
        self.assertEqual(entry['matched_members'],['FR','US']);self.assertTrue(entry['awarded'])

    def test_diversity_and_combined_filters(self):
        self.badge('continents','distinct_continents',{},3)
        self.badge('gardens','visit_count',{'regions':['greater-ithaca'],'subtypes':['garden']},1)
        self.badge('foreign_gardens','visit_count',{'subtypes':['garden'],'countries':['JP']},1)
        for i in (1,2,3,4):self.visit(i)
        award_patches(self.user_id);db.session.commit()
        self.assertEqual({b['code']:b['progress'] for b in patch_progress(self.user_id)},{'continents':3,'gardens':1,'foreign_gardens':1})

    def test_secrets_hide_rules_until_earned(self):
        badge=self.badge('secret_garden','destination_set',{'members':['wikidata:Q1']},1,secret=True,hint='Look for green')
        entry=self.client.get(f'/patches/{badge.id}',headers=self.headers).json
        self.assertTrue(entry['locked']);self.assertNotIn('requirements',entry);self.assertEqual(entry['name'],'Secret patch')
        self.visit(1);award_patches(self.user_id);db.session.commit()
        entry=self.client.get(f'/patches/{badge.id}',headers=self.headers).json
        self.assertFalse(entry['locked']);self.assertEqual(entry['name'],'secret_garden');self.assertEqual(len(entry['destinations']),1)

    def test_awards_survive_deletion_and_are_idempotent(self):
        self.badge('one','visit_count',{},1)
        visit=self.visit(1);award_patches(self.user_id);db.session.commit()
        award_patches(self.user_id);db.session.commit();self.assertEqual(UserBadge.query.count(),1)
        db.session.delete(visit);db.session.commit()
        entry=patch_progress(self.user_id)[0]
        self.assertTrue(entry['awarded']);self.assertEqual(entry['progress'],0)

    def test_invalid_rules_and_unknown_rules_do_not_award(self):
        for kind,rule,target in [('destination_set',{'members':[]},1),('destination_set',{'members':['x','x']},2),('country_set',{'members':['US']},2),('visit_count',{'anything':['x']},1),('visit_count',{},True),('unknown',{},1)]:
            with self.assertRaises(ValueError):validate_rule(kind,rule,target)
        self.badge('unknown','unknown',{},1);self.visit(1);award_patches(self.user_id);db.session.commit()
        self.assertEqual(UserBadge.query.count(),0)

    def record(self):
        return dict(key='wikidata:Q99',name='Legacy Place',category='point_of_interest',subtype='museum',state='New York',country_code='US',country='United States',latitude=42,longitude=-76,prominence=30,prominence_basis='wikimedia_sitelinks',source_url='https://www.wikidata.org/wiki/Q99',source_license='CC0-1.0',regions=['greater-ithaca'],aliases=[])

    def test_import_adopts_legacy_identity_and_is_repeatable(self):
        old=Destination(name='Legacy Place',category='point_of_interest',country='United States',latitude=42,longitude=-76)
        db.session.add(old);db.session.flush();old_id=old.id;self.visit(old_id);db.session.commit()
        record=self.record();validate_places([record],self.countries)
        result=import_snapshot(self.countries,[record],[]);db.session.commit()
        self.assertEqual(result['adopted_legacy'][0]['id'],old_id)
        for _ in range(2):import_snapshot(self.countries,[record],[]);db.session.commit()
        self.assertEqual(Destination.query.count(),5)
        self.assertEqual(db.session.get(Destination,old_id).catalog_key,'wikidata:Q99')
        self.assertEqual(Visit.query.one().destination_id,old_id)
        self.assertEqual(DestinationRegion.query.filter_by(destination_id=old_id).count(),1)

    def test_catalog_validation_rejects_duplicates_invalid_coords_and_sources(self):
        record=self.record()
        with self.assertRaises(ValueError):validate_places([record,record],self.countries)
        for field,value in [('latitude',float('nan')),('longitude',181),('source_license','unknown'),('country_code','ZZ'),('category','country')]:
            wrong={**record,field:value}
            with self.assertRaises(ValueError):validate_places([wrong],self.countries)

    def test_published_collection_cannot_silently_change(self):
        definition=dict(code='frozen',name='Frozen',description='Fixed',rule_type='destination_set',target_count=1,rule={'members':['wikidata:Q1']})
        import_snapshot(self.countries,[],[definition]);db.session.commit()
        changed={**definition,'rule':{'members':['wikidata:Q2']}}
        with self.assertRaises(ValueError):import_snapshot(self.countries,[],[changed])
        db.session.rollback()
        self.assertEqual(Badge.query.filter_by(code='frozen').one().rule_config,definition['rule'])


class PublishedSnapshotTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.countries, cls.places, cls.definitions = load_snapshot()

    def test_every_published_challenge_is_reachable(self):
        destinations = [SimpleNamespace(catalog_key=p['key'], country_code=p['country_code'], category=p['category'],
                        subtype=p['subtype'], regions=[SimpleNamespace(region_key=r) for r in p['regions']]) for p in self.places]
        continents = {code:c['continent'] for code,c in self.countries.items()}
        self.assertEqual(len(self.definitions),100)
        for definition in self.definitions:
            badge=SimpleNamespace(rule_type=definition['rule_type'],rule_config=definition['rule'])
            count,_=progress_for(badge,destinations,continents)
            self.assertGreaterEqual(count,definition['target_count'],definition['code'])

    def test_national_nine_and_alphabet_checklists_match_their_names(self):
        by_key={p['key']:p for p in self.places}
        national=next(b for b in self.definitions if b['code']=='california_national_nine')
        self.assertEqual(national['target_count'],9)
        self.assertTrue(all(by_key[key]['subtype']=='national_park' and 'california' in by_key[key]['regions'] for key in national['rule']['members']))
        california_parks=[p for p in self.places if 'california' in p['regions'] and p['subtype']=='national_park']
        self.assertEqual(len(california_parks),9)
        for b in self.definitions:
            if b['series']=='alphabet':
                letter=b['code'][-1].upper()
                self.assertTrue(all(self.countries[c]['name'].startswith(letter) for c in b['rule']['members']),b['code'])


if __name__=='__main__': unittest.main()
