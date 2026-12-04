import sys
import tempfile
import unittest
from pathlib import Path
from datetime import date
from sqlalchemy import text
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from app import create_app
from db import db, Visit, Destination, VisitPost, PostLike, PostReply, PostShare, Notification, User
from scores import rank_score


class ScoreTests(unittest.TestCase):
    def test_bands_singletons_endpoints_monotonicity(self):
        for sentiment,low,high,middle in [('good',6.8,10,8.4),('neutral',3.3,6.7,5),('bad',0,3,1.5)]:
            self.assertEqual(rank_score(sentiment,1,1),middle)
            for n in (2,3,10,100):
                scores=[rank_score(sentiment,p,n) for p in range(1,n+1)]
                self.assertEqual(scores[0],high);self.assertEqual(scores[-1],low)
                self.assertEqual(scores,sorted(scores,reverse=True))
                self.assertTrue(all(low<=x<=high for x in scores))
        self.assertIsNone(rank_score('good',None,1))


class SocialTests(unittest.TestCase):
    def setUp(self):
        self.app=create_app({'TESTING':True,'SQLALCHEMY_DATABASE_URI':'sqlite://'})
        self.context=self.app.app_context();self.context.push();self.client=self.app.test_client()
        self.accounts={}
        for name in ('alex','maya','jordan'):
            response=self.client.post('/auth/register',json={'username':name,'display_name':name.title(),'password':'test-password'})
            self.accounts[name]=(response.json['user']['id'],{'Authorization':'Bearer '+response.json['token']})
        for i in range(1,6):db.session.add(Destination(id=i,name=f'Place {i}',category='city' if i==5 else 'point_of_interest',latitude=42,longitude=-76))
        db.session.commit()

    def tearDown(self):
        db.session.remove();db.drop_all();db.engine.dispose();self.context.pop()

    def auth(self,name):return self.accounts[name][1]
    def uid(self,name):return self.accounts[name][0]
    def save(self,name='alex',place=1,**changes):
        data=dict(sentiment='good',rank_position=1,expected_order=[],notes='A memory',audience='public',visited_at=date.today().isoformat(),mode='past')
        data.update(changes)
        response=self.client.put(f'/visits/{place}',headers=self.auth(name),json=data)
        self.assertEqual(response.status_code,200,response.json)
        return response.json
    def feed(self,name='maya',scope='all'):return self.client.get('/feed?scope='+scope,headers=self.auth(name)).json['posts']
    def inbox(self,name):return self.client.get('/notifications',headers=self.auth(name)).json

    def test_scores_recalculate_after_insertion_rerank_category_change_and_delete(self):
        self.assertEqual(self.save()['score'],8.4)
        self.assertEqual(self.save(place=2,expected_order=[1],rank_position=2)['score'],6.8)
        self.assertEqual(self.save(place=3,expected_order=[1,2],rank_position=2)['score'],8.4)
        self.assertEqual(self.save(place=5)['score'],8.4)
        state=self.client.get('/sync',headers=self.auth('alex')).json
        self.assertEqual({v['destination_id']:v['score'] for v in state['visits']},{1:10,2:6.8,3:8.4,5:8.4})
        self.save(place=1,sentiment='neutral',mode='edit')
        self.client.delete('/visits/3',headers=self.auth('alex'))
        state=self.client.get('/sync',headers=self.auth('alex')).json
        self.assertEqual({v['destination_id']:v['score'] for v in state['visits']},{1:5,2:8.4,5:8.4})
        self.assertTrue(all(v['rank_position']==1 for v in state['visits']))

    def test_public_posts_visible_without_following_but_private_and_friends_stay_restricted(self):
        public=self.save();friends=self.save(place=2,expected_order=[1],rank_position=2,audience='friends')
        private=self.save(place=3,expected_order=[1,2],rank_position=3,audience='private')
        self.assertEqual([p['visit']['destination_id'] for p in self.feed()],[1])
        for item in (friends,private):
            self.assertEqual(self.client.get(f"/posts/{item['post_id']}",headers=self.auth('maya')).status_code,404)
        self.client.put(f"/following/{self.uid('alex')}",headers=self.auth('maya'))
        self.assertEqual({p['visit']['destination_id'] for p in self.feed()},{1,2})
        self.assertEqual(len(self.feed(scope='following')),2)
        self.assertEqual(self.client.get(f"/posts/{public['post_id']}").status_code,401)

    def test_like_comment_share_counts_notifications_and_idempotence(self):
        post=self.save()['post_id']
        for _ in range(2):
            result=self.client.put(f'/posts/{post}/like',headers=self.auth('maya'))
            self.assertEqual(result.json['like_count'],1);self.assertTrue(result.json['liked'])
        comment=self.client.post(f'/posts/{post}/comments',headers=self.auth('maya'),json={'text':'Great spot <script>alert(1)</script>'})
        self.assertEqual(comment.status_code,201)
        comments=self.client.get(f'/posts/{post}/comments',headers=self.auth('jordan')).json
        self.assertEqual(comments['comments'][0]['author']['display_name'],'Maya')
        for _ in range(2):
            self.assertEqual(self.client.post(f'/posts/{post}/shares',headers=self.auth('maya'),json={'recipient_id':self.uid('jordan')}).status_code,200)
        self.assertEqual(PostShare.query.count(),1)
        self.assertEqual(self.inbox('alex')['unread_count'],2)
        self.assertEqual(self.inbox('jordan')['unread_count'],1)
        self.assertEqual(self.inbox('maya')['unread_count'],0)
        self.assertEqual(self.feed('jordan')[0]['comment_count'],1)
        self.client.delete(f'/posts/{post}/like',headers=self.auth('maya'))
        self.assertEqual(self.feed()[0]['like_count'],0)
        self.client.put(f'/posts/{post}/like',headers=self.auth('maya'))
        self.assertEqual(self.inbox('alex')['unread_count'],2)

    def test_ranking_notifications_are_for_followers_not_self_and_not_duplicate_saves(self):
        self.client.put(f"/following/{self.uid('alex')}",headers=self.auth('maya'))
        self.save();self.save(mode='edit');self.save(mode='edit',notes='Changed only the review')
        self.assertEqual(self.inbox('maya')['unread_count'],1)
        self.assertEqual(self.inbox('jordan')['unread_count'],0)
        self.assertEqual(self.inbox('alex')['unread_count'],0)
        self.save(mode='edit',sentiment='neutral')
        self.assertEqual(self.inbox('maya')['unread_count'],2)
        self.save(place=2,audience='private')
        self.assertEqual(self.inbox('maya')['unread_count'],2)

    def test_private_transition_and_delete_remove_access_in_all_social_paths(self):
        post=self.save()['post_id']
        self.client.put(f'/posts/{post}/like',headers=self.auth('maya'))
        self.client.post(f'/posts/{post}/comments',headers=self.auth('maya'),json={'text':'A comment'})
        self.client.post(f'/posts/{post}/shares',headers=self.auth('maya'),json={'recipient_id':self.uid('jordan')})
        self.save(mode='edit',audience='private')
        self.assertEqual(self.feed(),[])
        self.assertEqual(self.inbox('jordan')['unread_count'],0)
        for path in (f'/posts/{post}',f'/posts/{post}/comments'):
            self.assertEqual(self.client.get(path,headers=self.auth('maya')).status_code,404)
        self.assertEqual(self.client.put(f'/posts/{post}/like',headers=self.auth('maya')).status_code,404)
        self.assertEqual(self.client.post(f'/posts/{post}/comments',headers=self.auth('maya'),json={'text':'hidden'}).status_code,404)
        self.assertEqual(self.client.post(f'/posts/{post}/shares',headers=self.auth('maya'),json={'recipient_id':self.uid('jordan')}).status_code,404)
        self.client.delete('/visits/1',headers=self.auth('alex'))
        for model in (VisitPost,PostLike,PostReply,PostShare,Notification):self.assertEqual(model.query.count(),0)

    def test_followers_only_post_cannot_be_shared_outside_its_audience(self):
        post=self.save(audience='friends')['post_id']
        self.client.put(f"/following/{self.uid('alex')}",headers=self.auth('maya'))
        self.assertEqual(self.client.post(f'/posts/{post}/shares',headers=self.auth('maya'),json={'recipient_id':self.uid('jordan')}).status_code,400)
        self.assertEqual(PostShare.query.count(),0)

    def test_comments_validate_authorization_and_pagination(self):
        post=self.save()['post_id']
        for text in ('','  ','x'*1001,None,[] ):
            self.assertEqual(self.client.post(f'/posts/{post}/comments',headers=self.auth('maya'),json={'text':text}).status_code,400)
        for i in range(3):self.client.post(f'/posts/{post}/comments',headers=self.auth('maya'),json={'text':str(i)})
        one=self.client.get(f'/posts/{post}/comments?per_page=2',headers=self.auth('jordan')).json
        two=self.client.get(f'/posts/{post}/comments?per_page=2&page=2',headers=self.auth('jordan')).json
        self.assertTrue(one['has_more']);self.assertFalse(two['has_more'])
        reply=one['comments'][0]['id']
        self.assertEqual(self.client.delete(f'/posts/{post}/comments/{reply}',headers=self.auth('jordan')).status_code,403)
        self.assertEqual(self.client.delete(f'/posts/{post}/comments/{reply}',headers=self.auth('alex')).status_code,204)

    def test_notifications_read_are_scoped_and_do_not_mark_later_events(self):
        post=self.save()['post_id']
        self.client.put(f'/posts/{post}/like',headers=self.auth('maya'))
        first=self.inbox('alex')['latest_id']
        self.client.post(f'/posts/{post}/comments',headers=self.auth('jordan'),json={'text':'Another comment'})
        self.client.put('/notifications/read',headers=self.auth('maya'),json={'through_id':99999})
        self.assertEqual(self.inbox('alex')['unread_count'],2)
        self.client.put('/notifications/read',headers=self.auth('alex'),json={'through_id':first})
        self.assertEqual(self.inbox('alex')['unread_count'],1)
        last=self.inbox('alex')['latest_id']
        self.client.put('/notifications/read',headers=self.auth('alex'),json={'ids':[last]})
        self.assertEqual(self.inbox('alex')['unread_count'],0)


class SocialMigrationTests(unittest.TestCase):
    def test_unranked_legacy_visits_get_contiguous_positions_without_becoming_public(self):
        with tempfile.TemporaryDirectory() as folder:
            config={'TESTING':True,'SQLALCHEMY_DATABASE_URI':f'sqlite:///{folder}/legacy.db'}
            app=create_app(config)
            with app.app_context():
                db.session.add(User(id=1,username='legacy'));db.session.flush()
                for i,rank in ((1,4),(2,None),(3,4)):
                    db.session.add(Destination(id=i,name=str(i),category='city',latitude=1,longitude=1));db.session.flush()
                    db.session.add(Visit(user_id=1,destination_id=i,sentiment='good',rank_position=rank,audience='friends' if i==1 else 'private'))
                db.session.execute(text("DELETE FROM wandr_migrations WHERE name='ranked_social_v1'"));db.session.commit();db.session.remove();db.engine.dispose()
            for _ in range(2):
                app=create_app(config)
                with app.app_context():
                    visits=Visit.query.order_by(Visit.rank_position).all()
                    self.assertEqual([v.destination_id for v in visits],[1,3,2])
                    self.assertEqual([v.rank_position for v in visits],[1,2,3])
                    self.assertEqual([v.audience for v in visits],['friends','private','private'])
                    self.assertEqual(VisitPost.query.count(),3);self.assertEqual(Notification.query.count(),0)
                    db.session.remove();db.engine.dispose()
