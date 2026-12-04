"""Public ranked posts, permission-checked interactions, and persistent inboxes."""
from sqlalchemy import or_, and_, func
from flask import jsonify, request, g
from werkzeug.exceptions import BadRequest, NotFound, Forbidden
from db import db, User, Visit, Follow, VisitPost, PostLike, PostReply, PostShare, Notification, utcnow
from scores import visit_scores, scored_visit


def visible_visit(viewer_id):
    following = db.session.query(Follow.following_id).filter(Follow.follower_id == viewer_id)
    return or_(Visit.audience == 'public', Visit.user_id == viewer_id,
               and_(Visit.audience == 'friends', Visit.user_id.in_(following)))


def can_view(post, viewer_id):
    visit = post.visit
    return visit.audience == 'public' or visit.user_id == viewer_id or (
        visit.audience == 'friends' and Follow.query.filter_by(follower_id=viewer_id, following_id=visit.user_id).first() is not None)


def ensure_post(visit):
    post = VisitPost.query.filter_by(visit_id=visit.id).first()
    if not post:
        post = VisitPost(visit=visit, created_at=visit.created_at or utcnow(), updated_at=visit.updated_at or utcnow())
        db.session.add(post); db.session.flush()
    return post


def notify(recipient_id, actor_id, post_id, kind, reply_id=None):
    if recipient_id != actor_id:
        db.session.add(Notification(recipient_id=recipient_id, actor_id=actor_id, post_id=post_id, kind=kind, reply_id=reply_id))


def record_visit(visit, previous):
    post = ensure_post(visit)
    current = (visit.sentiment, visit.rank_position, visit.audience, visit.notes, visit.visited_at)
    if current == previous: return
    post.updated_at = utcnow()
    ranked = previous is None or current[:2] != previous[:2] or previous[2] == 'private'
    if ranked and visit.audience in ('public', 'friends'):
        for follow in Follow.query.filter_by(following_id=visit.user_id):
            notify(follow.follower_id, visit.user_id, post.id, 'ranking')


def post_json(posts, viewer_id):
    if not posts: return []
    ids = [p.id for p in posts]
    scores = visit_scores([p.visit for p in posts])
    likes = dict(db.session.query(PostLike.post_id,func.count(PostLike.id)).filter(PostLike.post_id.in_(ids)).group_by(PostLike.post_id).all())
    replies = dict(db.session.query(PostReply.post_id,func.count(PostReply.id)).filter(PostReply.post_id.in_(ids)).group_by(PostReply.post_id).all())
    shares = dict(db.session.query(PostShare.post_id,func.count(PostShare.id)).filter(PostShare.post_id.in_(ids)).group_by(PostShare.post_id).all())
    liked = {row.post_id for row in PostLike.query.filter(PostLike.post_id.in_(ids),PostLike.user_id==viewer_id)}
    return [dict(id=p.id, author=p.visit.user.to_dict(), visit=scored_visit(p.visit,scores),
                 created_at=p.created_at.isoformat(), updated_at=p.updated_at.isoformat(),
                 like_count=likes.get(p.id,0), comment_count=replies.get(p.id,0), share_count=shares.get(p.id,0),
                 liked=p.id in liked) for p in posts]


def inbox_query(viewer_id):
    return Notification.query.join(VisitPost).join(Visit).filter(Notification.recipient_id==viewer_id, visible_visit(viewer_id))


def unread_count(viewer_id):
    return inbox_query(viewer_id).filter(Notification.read_at.is_(None)).count()


def register_social(app, authenticated, body):
    def post_or_404(post_id, lock=False):
        query = VisitPost.query.filter_by(id=post_id)
        post = query.first()
        if not post: raise NotFound('Post not found or no longer shared.')
        if lock:
            # Serialize interactions with privacy changes/deletion on PostgreSQL.
            db.session.query(Visit).filter_by(id=post.visit_id).with_for_update().one()
            db.session.refresh(post.visit)
        if not can_view(post,g.user.id): raise NotFound('Post not found or no longer shared.')
        return post

    def paging(default=30):
        page=request.args.get('page',1,type=int); size=request.args.get('per_page',default,type=int)
        if page is None or size is None or page<1 or size<1: raise BadRequest('Invalid page.')
        return page,min(size,100)

    @app.get('/feed')
    @authenticated
    def feed():
        scope=request.args.get('scope','all')
        if scope not in ('all','following'): raise BadRequest('Choose Everyone or Following.')
        query=VisitPost.query.join(Visit).filter(visible_visit(g.user.id),Visit.audience!='private')
        if scope=='following':
            query=query.filter(Visit.user_id.in_(db.session.query(Follow.following_id).filter_by(follower_id=g.user.id)))
        if request.args.get('reviews')=='true': query=query.filter(Visit.notes.isnot(None),Visit.notes!='')
        page,size=paging()
        result=query.order_by(VisitPost.updated_at.desc(),VisitPost.id.desc()).paginate(page=page,per_page=size,error_out=False)
        return jsonify(posts=post_json(result.items,g.user.id),total=result.total,page=page,has_more=result.has_next)

    @app.get('/people/<int:person_id>/posts')
    @authenticated
    def person_posts(person_id):
        user=db.session.get(User,person_id)
        if not user: raise NotFound('Traveler not found.')
        page,size=paging()
        result=(VisitPost.query.join(Visit).filter(Visit.user_id==person_id,visible_visit(g.user.id),Visit.audience!='private')
                .order_by(VisitPost.updated_at.desc(),VisitPost.id.desc()).paginate(page=page,per_page=size,error_out=False))
        return jsonify(person=user.to_dict(),posts=post_json(result.items,g.user.id),total=result.total,page=page,has_more=result.has_next)

    @app.get('/posts/<int:post_id>')
    @authenticated
    def post_detail(post_id):
        return jsonify(post_json([post_or_404(post_id)],g.user.id)[0])

    @app.put('/posts/<int:post_id>/like')
    @app.delete('/posts/<int:post_id>/like')
    @authenticated
    def like(post_id):
        post=post_or_404(post_id,True)
        existing=PostLike.query.filter_by(post_id=post_id,user_id=g.user.id).first()
        if request.method=='PUT' and not existing:
            db.session.add(PostLike(post_id=post_id,user_id=g.user.id))
            # Re-liking does not repeatedly notify the same owner.
            if not Notification.query.filter_by(post_id=post_id,actor_id=g.user.id,kind='like').first():
                notify(post.visit.user_id,g.user.id,post_id,'like')
        elif request.method=='DELETE' and existing: db.session.delete(existing)
        db.session.commit()
        return jsonify(post_json([post],g.user.id)[0])

    @app.get('/posts/<int:post_id>/comments')
    @authenticated
    def comments(post_id):
        post_or_404(post_id)
        page,size=paging()
        rows=PostReply.query.filter_by(post_id=post_id).order_by(PostReply.id).paginate(page=page,per_page=size,error_out=False)
        return jsonify(comments=[dict(id=r.id,author=r.user.to_dict(),text=r.text,created_at=r.created_at.isoformat()) for r in rows.items],
                       page=page,total=rows.total,has_more=rows.has_next)

    @app.post('/posts/<int:post_id>/comments')
    @authenticated
    def comment_create(post_id):
        post=post_or_404(post_id,True)
        text=body().get('text')
        if not isinstance(text,str) or not 1<=len(text.strip())<=1000: raise BadRequest('Write a comment of 1–1,000 characters.')
        reply=PostReply(post_id=post_id,user_id=g.user.id,text=text.strip())
        db.session.add(reply);db.session.flush()
        notify(post.visit.user_id,g.user.id,post_id,'comment',reply.id)
        db.session.commit()
        return jsonify(id=reply.id,author=g.user.to_dict(),text=reply.text,created_at=reply.created_at.isoformat()),201

    @app.delete('/posts/<int:post_id>/comments/<int:reply_id>')
    @authenticated
    def comment_delete(post_id,reply_id):
        post=post_or_404(post_id,True)
        reply=PostReply.query.filter_by(id=reply_id,post_id=post_id).first()
        if not reply: raise NotFound('Comment not found.')
        if g.user.id not in (reply.user_id,post.visit.user_id): raise Forbidden('You can remove your own comments or comments on your posts.')
        db.session.delete(reply);db.session.commit()
        return '',204

    @app.post('/posts/<int:post_id>/shares')
    @authenticated
    def share(post_id):
        post=post_or_404(post_id,True)
        recipient_id=body().get('recipient_id')
        if type(recipient_id) is not int or recipient_id==g.user.id or not db.session.get(User,recipient_id):
            raise BadRequest('Choose another traveler.')
        if not can_view(post,recipient_id): raise BadRequest('This traveler cannot see this post. Only public posts can be shared with everyone.')
        if not PostShare.query.filter_by(post_id=post_id,sender_id=g.user.id,recipient_id=recipient_id).first():
            db.session.add(PostShare(post_id=post_id,sender_id=g.user.id,recipient_id=recipient_id))
            notify(recipient_id,g.user.id,post_id,'share')
        db.session.commit()
        return jsonify(shared=True)

    @app.get('/notifications')
    @authenticated
    def notifications():
        page,size=paging()
        query=inbox_query(g.user.id)
        rows=query.order_by(Notification.id.desc()).paginate(page=page,per_page=size,error_out=False)
        return jsonify(notifications=[dict(id=n.id,kind=n.kind,actor=n.actor.to_dict(),post_id=n.post_id,
                            destination=n.post.visit.destination.name,read=n.read_at is not None,created_at=n.created_at.isoformat()) for n in rows.items],
                       unread_count=unread_count(g.user.id),page=page,has_more=rows.has_next,
                       latest_id=query.with_entities(func.max(Notification.id)).scalar() or 0)

    @app.put('/notifications/read')
    @authenticated
    def notification_read():
        data=body(); ids=data.get('ids'); through=data.get('through_id')
        query=Notification.query.filter_by(recipient_id=g.user.id,read_at=None)
        if ids is not None:
            if not isinstance(ids,list) or len(ids)>100 or any(type(x) is not int for x in ids): raise BadRequest('Invalid notification IDs.')
            query=query.filter(Notification.id.in_(ids))
        elif type(through) is int and through>=0: query=query.filter(Notification.id<=through)
        else: raise BadRequest('Specify notification IDs or the last displayed notification.')
        query.update({'read_at':utcnow()},synchronize_session=False);db.session.commit()
        return jsonify(unread_count=unread_count(g.user.id))
