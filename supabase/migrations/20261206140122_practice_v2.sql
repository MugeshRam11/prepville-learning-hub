alter table public.question_answer_keys add column editor_config jsonb, add column hint text;
alter table public.question_bank drop constraint question_bank_answer_type_check,
 add constraint question_bank_answer_type_check check(answer_type in ('text_equation','short_answer','multiple_choice','working_box','graph_plot','drag_drop','arrange_order','image_drop','image_fill_blanks','venn_drag'));
alter table public.question_subquestions drop constraint question_subquestions_answer_type_check,
 add constraint question_subquestions_answer_type_check check(answer_type in ('text_equation','short_answer','multiple_choice','working_box','graph_plot','drag_drop','arrange_order','image_drop','image_fill_blanks','venn_drag'));

-- Allow only typed display fields through the public graph boundary.
create function practice_private.graph_display(g jsonb) returns jsonb
language plpgsql immutable set search_path='' as $$
declare c jsonb:=g->'canvas'; tools jsonb:=g->'allowedTools'; field text;
begin
 if jsonb_typeof(c) is distinct from 'object' or jsonb_typeof(tools) is distinct from 'array'
 then raise exception 'Configure graph axes and tools'; end if;
 if c-'xMin'-'xMax'-'yMin'-'yMax'-'gridStep'-'showNumbers'-'showAxisLabels'<>'{}'
 or jsonb_typeof(c->'showNumbers') is distinct from 'boolean'
 or jsonb_typeof(c->'showAxisLabels') is distinct from 'boolean'
 or not (tools <@ '["point","line","segment","move","fill_blank","erase"]' and tools ?| array['point','line','segment','fill_blank'])
 then raise exception 'Invalid graph display fields or tools'; end if;
 foreach field in array array['xMin','xMax','yMin','yMax','gridStep'] loop
   if jsonb_typeof(c->field) is distinct from 'number' or abs((c->>field)::numeric)>1000000 then raise exception 'Invalid graph field %',field; end if;
 end loop;
 if (c->>'gridStep')::numeric<=0 or (c->>'xMax')::numeric<=(c->>'xMin')::numeric or (c->>'yMax')::numeric<=(c->>'yMin')::numeric
 or greatest((c->>'xMax')::numeric-(c->>'xMin')::numeric,(c->>'yMax')::numeric-(c->>'yMin')::numeric)>500*(c->>'gridStep')::numeric
 then raise exception 'Check graph bounds and grid spacing'; end if;
 return jsonb_build_object('canvas',c,'allowedTools',tools);
end $$;
-- Project only scalar display properties. Never copy nested editor objects.
create function practice_private.display_items(items jsonb, fields text[], scramble boolean default false)
returns jsonb language sql immutable set search_path='' as $$
 select coalesce(jsonb_agg((select jsonb_object_agg(key,value) from jsonb_each(item)
   where key=any(fields) and jsonb_typeof(value) in ('string','number','boolean'))
   order by case when scramble then md5(item->>'id') end,ord),'[]')
 from jsonb_array_elements(items) with ordinality as a(item,ord)
$$;

create function practice_private.display_config(kind text,g jsonb) returns jsonb
language plpgsql immutable security definer set search_path='' as $$
declare
 labels text[]:=array['id','content','type','imageUrl'];
 zones text[]:=array['id','x','y','width','height','label','placeholder','inputMode','marks'];
begin
 if exists(select from jsonb_each(coalesce(g,'{}')) e where e.key in ('instruction','imageUrl','mode') and jsonb_typeof(e.value) not in ('string','null'))
 or exists(select from jsonb_each(coalesce(g->'setLabels','{}')) e where jsonb_typeof(e.value)<>'string')
 then raise exception 'Display labels must be plain strings'; end if;
 case kind
 when 'multiple_choice' then
   if not (g ? 'mode') then return null; end if;
   return jsonb_build_object('mode',case when g->>'mode'='multiple' then 'multiple' else 'single' end,
     'options',practice_private.display_items(g->'options',array['id','label','content']));
 when 'graph_plot' then return practice_private.graph_display(g);
 when 'drag_drop' then return jsonb_build_object(
   'sourceItems',practice_private.display_items(g->'sourceItems',labels,true),
   'targetItems',practice_private.display_items(g->'targetItems',labels));
 when 'arrange_order' then return jsonb_build_object('instruction',g->>'instruction',
   'items',practice_private.display_items(g->'items',labels,true));
 when 'image_drop' then return jsonb_build_object('imageUrl',g->>'imageUrl',
   'zones',practice_private.display_items(g->'zones',zones),
   'elements',practice_private.display_items(g->'elements',labels,true));
 when 'image_fill_blanks' then return jsonb_build_object('imageUrl',g->>'imageUrl',
   'zones',practice_private.display_items(g->'zones',zones));
 when 'venn_drag' then return jsonb_build_object('draggables',practice_private.display_items(g->'draggables',array['id','label'],true),
   'setLabels',jsonb_build_object('A',coalesce(g#>>'{setLabels,A}','A'),'B',coalesce(g#>>'{setLabels,B}','B'),
   'universal',coalesce(g#>>'{setLabels,universal}','ξ')));
 else return null;
 end case;
end $$;
create function practice_private.safe_display(kind text,c jsonb) returns boolean language sql immutable set search_path=''
 return coalesce(practice_private.display_config(kind,c)=c,practice_private.valid_answer_config(c));
alter table public.question_bank drop constraint practice_safe_config,
 add constraint practice_safe_config check(practice_private.safe_display(answer_type,answer_config)) not valid;
alter table public.question_subquestions drop constraint practice_safe_part_config,
 add constraint practice_safe_part_config check(practice_private.safe_display(answer_type,answer_config)) not valid;

create function practice_private.item_ids(items jsonb) returns text[] language plpgsql immutable set search_path='' as $$
declare ids text[];
begin
 select array_agg(distinct x->>'id' order by x->>'id') into ids from jsonb_array_elements(items) x;
 if ids is null or cardinality(ids)<>jsonb_array_length(items) or array_position(ids,null) is not null or ''=any(ids)
 then raise exception 'Add items with unique IDs'; end if;
 return ids;
end $$;
create function practice_private.check_editor(kind text,g jsonb) returns void language plpgsql set search_path='' as $$
declare ids text[]; targets text[]; assigned text[]; z jsonb;
begin
 if kind in ('image_drop','image_fill_blanks') then
   if coalesce(g->>'imageUrl','') !~ '^(https://|/[^/])' then raise exception 'Add a question image'; end if;
   ids:=practice_private.item_ids(g->'zones');
   for z in select value from jsonb_array_elements(g->'zones') loop
     if not (z ?& array['x','y','width','height']) or (z->>'width')::numeric<=0 or (z->>'height')::numeric<=0
     then raise exception 'Set each image zone position and size'; end if;
   end loop;
 end if;
 case kind
 when 'multiple_choice' then
   if g is null then return; end if;
   ids:=practice_private.item_ids(g->'options');
   assigned:=array(select value from jsonb_array_elements_text(g->'correctOptionIds'));
   if cardinality(ids)<2 or cardinality(assigned)=0 or not assigned <@ ids
     or cardinality(assigned)<>(select count(distinct x) from unnest(assigned) x)
     or (g->>'mode'='single' and cardinality(assigned)<>1)
     or exists(select from jsonb_array_elements(g->'options') o where nullif(trim(o->>'content'),'') is null)
   then raise exception 'Enter options and select the correct choice(s)'; end if;
 when 'graph_plot' then
   if coalesce(jsonb_array_length(g#>'{expectedAnswer,points}'),0)+coalesce(jsonb_array_length(g#>'{expectedAnswer,lines}'),0)+coalesce(jsonb_array_length(g#>'{expectedAnswer,blanks}'),0)=0
   then raise exception 'Draw the expected graph before publishing'; end if;
 when 'arrange_order' then
   ids:=practice_private.item_ids(g->'items');
   if cardinality(ids)<2 or ids<>array(select value from jsonb_array_elements_text(g->'correctOrder') order by value)
   then raise exception 'Set the complete correct order'; end if;
 when 'drag_drop' then
   ids:=practice_private.item_ids(g->'sourceItems'); targets:=practice_private.item_ids(g->'targetItems');
   if ids<>array(select key from jsonb_each_text(g->'correctMatches') order by key)
    or targets<>array(select value from jsonb_each_text(g->'correctMatches') order by value)
   then raise exception 'Match each source and target once'; end if;
 when 'image_drop' then
   targets:=practice_private.item_ids(g->'elements');
   if ids<>array(select key from jsonb_each_text(g->'answers') order by key)
     or exists(select from jsonb_each_text(g->'answers') where value is null or not value=any(targets))
   then raise exception 'Assign a valid element to every zone'; end if;
 when 'image_fill_blanks' then
   if exists(select from jsonb_array_elements(g->'zones') z1 where not exists
     (select from jsonb_array_elements(z1->'expectedAnswers') a where nullif(trim(a->>'value'),'') is not null))
   then raise exception 'Add an expected answer to each blank'; end if;
 when 'venn_drag' then
   ids:=practice_private.item_ids(g->'draggables');
   assigned:=array(select v from jsonb_each(g->'correct_answer') e cross join lateral jsonb_array_elements_text(e.value) v
     where e.key in ('A_only','B_only','intersection','outside') order by v);
   if ids<>assigned then raise exception 'Assign every label to one Venn region'; end if;
 else return;
 end case;
end $$;
create function practice_private.check_editor_publication() returns trigger language plpgsql security definer set search_path='' as $$
declare r record;
begin
 if not new.is_published then return null; end if;
 for r in
   select new.answer_type kind,k.editor_config g from public.question_answer_keys k where k.question_id=new.id
   union all select p.answer_type,k.editor_config from public.question_subquestions p join public.question_answer_keys k on k.subquestion_id=p.id where p.question_id=new.id
 loop perform practice_private.check_editor(r.kind,r.g); end loop;
 return null;
end $$;
create constraint trigger validate_editor_publication after insert or update on public.question_bank
deferrable initially deferred for each row execute function practice_private.check_editor_publication();

-- Additive catalogue metadata. Keep the original vector for legacy clients.
alter table public.question_subquestions add column tags text[] not null default '{}';
alter table public.question_bank add column part_search text not null default '', add column unit text not null default '',
 add column keywords text[] not null default '{}';
create function practice_private.bank_terms(tags text[]) returns text
 language sql immutable parallel safe set search_path='' as $$select array_to_string(tags,' ')$$;
alter table public.question_bank add column catalogue_terms tsvector generated always as
 (to_tsvector('simple',coalesce(topic,'')||' '||coalesce(question_text,'')||' '||coalesce(subtopic,'')||' '||
 coalesce(command_term,'')||' '||unit||' '||practice_private.bank_terms(keywords)||' '||part_search)) stored;
create index bank_terms_idx on public.question_bank using gin(catalogue_terms);
create index bank_unit_idx on public.question_bank(lower(unit),myp_year,difficulty) where is_published and review_status='approved';
create or replace function public.save_bank_question(p_question jsonb,p_id uuid default null,p_batch uuid default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare
 q public.question_bank;
 part public.question_subquestions;
 item jsonb;
 qid uuid:=coalesce(p_id,gen_random_uuid());
 parts uuid[]:='{}';
 total integer:=0;
 revision boolean:=false;
begin
 if auth.uid() is null or not public.has_role(auth.uid(),'admin'::text) then raise insufficient_privilege; end if;
 q:=jsonb_populate_record(null::public.question_bank,p_question);
 if q.answer_type='multiple_choice' and p_question->'editor_config' ? 'mode' then
   q.answer_config:=practice_private.display_config(q.answer_type,p_question->'editor_config');
   p_question:=jsonb_set(p_question,'{answer_key}',to_jsonb(coalesce(case when q.answer_config->>'mode'='multiple'
     then (p_question#>'{editor_config,correctOptionIds}')::text else p_question#>>'{editor_config,correctOptionIds,0}' end,'')));
 end if;
 if q.answer_type in ('graph_plot','drag_drop','arrange_order','image_drop','image_fill_blanks','venn_drag') then q.answer_config:=practice_private.display_config(q.answer_type,p_question->'editor_config'); end if;
 if (q.programme,q.subject) is distinct from ('MYP'::text,'mathematics'::text)
 or q.myp_year is null or nullif(trim(q.topic),'') is null or nullif(trim(q.question_text),'') is null
 then raise exception 'Year, topic and question text are required for MYP Mathematics'; end if;
 if p_batch is not null then
   if p_id is not null then raise exception 'Imports must create new questions'; end if;
   perform pg_advisory_xact_lock(hashtextextended(lower(trim(q.question_text)),0));
   if exists(select from public.question_bank where lower(trim(question_text))=lower(trim(q.question_text))) then
     raise exception 'Duplicate question' using errcode='23505';
   end if;
   q.review_status:='review_pending'; q.is_published:=false;
 end if;
 if p_id is not null then
   perform from public.question_bank where id=p_id for update;
   if not found then raise exception 'Unknown question'; end if;
   if exists(select from public.practice_session_questions where question_id=p_id) then
      -- Preserve the prompts, keys and part identities used for historical grading.
      revision:=true;
      qid:=gen_random_uuid();
      update public.question_bank set review_status='archived',is_published=false where id=p_id;
   end if;
 end if;
 insert into public.question_bank(id,programme,subject,myp_year,strand,unit,keywords,topic,subtopic,difficulty,question_type,
 command_term,question_text,image_url,marks,answer_type,answer_config,is_published,review_status,created_by,import_batch_id)
 values(qid,q.programme,q.subject,q.myp_year,q.strand,trim(coalesce(q.unit,'')),array(select distinct lower(trim(tag)) from unnest(q.keywords) tag where trim(tag)<>'' order by 1),q.topic,q.subtopic,q.difficulty,q.question_type,q.command_term,
 q.question_text,q.image_url,q.marks,q.answer_type,coalesce(q.answer_config,'{}'),coalesce(q.is_published,false),coalesce(q.review_status,'draft'),auth.uid(),p_batch)
 on conflict(id) do update set unit=excluded.unit,keywords=excluded.keywords,myp_year=q.myp_year,strand=q.strand,topic=q.topic,subtopic=q.subtopic,difficulty=q.difficulty,
 question_type=q.question_type,command_term=q.command_term,question_text=q.question_text,image_url=q.image_url,
 marks=q.marks,answer_type=q.answer_type,answer_config=excluded.answer_config,is_published=q.is_published,review_status=q.review_status;
 if q.question_type='multi_part' then
   for item in select value from jsonb_array_elements(p_question->'subquestions') loop
     part:=jsonb_populate_record(null::public.question_subquestions,item);
     if part.answer_type='multiple_choice' and item->'editor_config' ? 'mode' then
       part.answer_config:=practice_private.display_config(part.answer_type,item->'editor_config');
       item:=jsonb_set(item,'{answer_key}',to_jsonb(coalesce(case when part.answer_config->>'mode'='multiple'
         then (item#>'{editor_config,correctOptionIds}')::text else item#>>'{editor_config,correctOptionIds,0}' end,'')));
     end if;
     if part.answer_type in ('graph_plot','drag_drop','arrange_order','image_drop','image_fill_blanks','venn_drag') then part.answer_config:=practice_private.display_config(part.answer_type,item->'editor_config'); end if;
     if part.id is not null and not exists(select from public.question_subquestions where id=part.id and question_id=coalesce(p_id,qid))
       then raise exception 'Part does not belong to this question'; end if;
     if nullif(trim(part.sub_question_text),'') is null or nullif(trim(part.label),'') is null or part.id=any(parts)
       then raise exception 'Invalid part'; end if;
     part.id:=case when revision then gen_random_uuid() else coalesce(part.id,gen_random_uuid()) end;
     insert into public.question_subquestions(id,question_id,label,tags,marks,answer_type,answer_config,command_term,sub_question_text,sub_question_image_url,order_index)
     values(part.id,qid,part.label,array(select distinct lower(trim(tag)) from unnest(part.tags) tag where trim(tag)<>'' order by 1),part.marks,part.answer_type,coalesce(part.answer_config,'{}'),part.command_term,part.sub_question_text,part.sub_question_image_url,cardinality(parts))
     on conflict(id) do update set label=part.label,tags=excluded.tags,marks=part.marks,answer_type=part.answer_type,
     answer_config=excluded.answer_config,sub_question_image_url=part.sub_question_image_url,command_term=part.command_term,sub_question_text=part.sub_question_text,order_index=cardinality(parts);
     insert into public.question_answer_keys(subquestion_id,answer_key,solution,hint,editor_config,marking_rubric)
     values(part.id,coalesce(item->>'answer_key',''),item->>'solution',item->>'hint',case when part.answer_type in ('multiple_choice','graph_plot','drag_drop','arrange_order','image_drop','image_fill_blanks','venn_drag') then item->'editor_config' end,coalesce(item->'marking_rubric','[]'))
     on conflict(subquestion_id) do update set answer_key=excluded.answer_key,solution=excluded.solution,hint=excluded.hint,editor_config=excluded.editor_config,
     marking_rubric=coalesce(item->'marking_rubric',question_answer_keys.marking_rubric);
     parts:=array_append(parts,part.id); total:=total+part.marks;
   end loop;
   if cardinality(parts)=0 or total<>q.marks then raise exception 'Part marks must sum to question marks'; end if;
   delete from public.question_answer_keys where question_id=qid;
 else
   insert into public.question_answer_keys(question_id,answer_key,solution,hint,editor_config,marking_rubric)
   values(qid,coalesce(p_question->>'answer_key',''),p_question->>'solution',p_question->>'hint',case when q.answer_type in ('multiple_choice','graph_plot','drag_drop','arrange_order','image_drop','image_fill_blanks','venn_drag') then p_question->'editor_config' end,coalesce(p_question->'marking_rubric','[]'))
   on conflict(question_id) do update set answer_key=excluded.answer_key,solution=excluded.solution,hint=excluded.hint,editor_config=excluded.editor_config,
   marking_rubric=coalesce(p_question->'marking_rubric',question_answer_keys.marking_rubric);
 end if;
 delete from public.question_subquestions where question_id=qid and not(id=any(parts));
 update public.question_bank set part_search=coalesce((select string_agg(p.sub_question_text||' '||array_to_string(p.tags,' '),' ' order by p.order_index)
   from public.question_subquestions p where p.question_id=qid),'') where id=qid;
 return qid;
end $$;
revoke all on function public.save_bank_question(jsonb,uuid,uuid) from public,anon;
grant execute on function public.save_bank_question(jsonb,uuid,uuid) to authenticated;

create or replace view public.practice_catalogue with (security_invoker=true) as
select q.id,q.question_text,q.image_url,q.topic,q.subtopic,q.strand,q.myp_year,q.difficulty,q.question_type,
 q.marks,q.created_at,q.catalogue_terms as search_document,
 coalesce(h.attempt_status,'unattempted') as attempt_status,h.is_correct,q.unit,(select count(*)::int from public.question_subquestions p where p.question_id=q.id) as part_count
from public.question_bank q left join (
 select distinct on (sq.question_id) sq.question_id,sq.attempt_status,sq.is_correct
 from public.practice_sessions s join public.practice_session_questions sq on sq.session_id=s.id
 where s.user_id=(select auth.uid()) and sq.attempt_status<>'unattempted'
 order by sq.question_id,(sq.attempt_status in ('evaluated','submitted')) desc,sq.updated_at desc,sq.id
) h on h.question_id=q.id
where q.programme='MYP' and q.subject='mathematics' and q.is_published and q.review_status='approved' and q.myp_year in ('Year 1','Year 2','Year 3','Year 4','Year 5');
grant select on public.practice_catalogue to authenticated;

alter table public.practice_sessions add column deadline_at timestamptz,
 add column source text generated always as (case when session_mode='paper' then 'student_paper' else 'study' end) stored;
create index practice_owner_recent on public.practice_sessions(user_id,created_at desc);
create function practice_private.enforce_paper_deadline() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.attempt_status='draft' and exists(select from public.practice_sessions s where s.id=new.session_id and s.deadline_at<=clock_timestamp())
 then raise exception 'Paper deadline passed. Only previously synced answers can be submitted.'; end if;
 return new;
end $$;
create trigger enforce_paper_deadline before update of student_answer on public.practice_session_questions
 for each row execute function practice_private.enforce_paper_deadline();

create or replace function public.generate_practice_session(p_title text,p_count integer,p_filters jsonb default '{}')
returns table(session_id uuid,total_questions integer) language plpgsql security definer set search_path='' as $$
declare
 student uuid:=auth.uid(); token uuid:=(p_filters->>'request_id')::uuid; sid uuid;
 minutes integer:=(p_filters->>'minutes')::integer; target bigint:=(p_filters->>'target_marks')::bigint; available int; ids uuid[]; manual uuid[];
begin
 if student is null then raise insufficient_privilege; end if;
 if p_count is null or p_count not between 1 and 50 then raise exception 'Choose 1 to 50 questions'; end if;
 if token is not null then
   perform pg_advisory_xact_lock(hashtextextended(student::text||token::text,0));
   return query select s.id,s.total_questions from public.practice_sessions s where s.user_id=student and s.request_id=token;
   if found then return; end if;
 end if;
 if p_filters ? 'question_ids' then
   manual:=array(select value::uuid from jsonb_array_elements_text(p_filters->'question_ids'));
   if cardinality(manual)<>p_count or (select count(distinct id) from unnest(manual) id)<>p_count then
     raise exception 'Selection must contain the requested number of unique questions'; end if;
 end if;

 perform pg_advisory_xact_lock(hashtextextended('paper:'||student::text,0));
 if (select count(*) from public.practice_sessions where user_id=student and session_mode='paper' and created_at>now()-interval '1 minute')>=30
 then raise exception 'Too many papers. Retry in a minute.'; end if;
 if minutes is not null and minutes not between 1 and 480 then raise exception 'Choose 1 to 480 minutes'; end if;
 if target<=0 or pg_column_size(p_filters)>16384 or p_filters->>'subject'<>'mathematics'
    or p_filters->>'programme'<>'MYP' then raise exception 'Invalid marks, scope or filter size'; end if;
 -- Rank once. The same parent cannot appear in two mark groups.
 with recursive history as (
   select sq.question_id, sum(r.earned) earned,sum(r.maximum) filter(where r.earned is not null) possible
   from public.practice_sessions s join public.practice_session_questions sq on sq.session_id=s.id
   left join public.practice_part_results r on r.session_question_id=sq.id
   where s.user_id=student and sq.attempt_status<>'unattempted' group by sq.question_id
 ), mastery as (
   select lower(q.unit) u,lower(q.topic) t,sum(h.earned)::numeric/nullif(sum(h.possible),0) ratio
   from history h join public.question_bank q on q.id=h.question_id group by 1,2
 ), pool as materialized (
   select q.id,q.marks,q.xmin version,row_number() over(order by array_position(manual,q.id),
     case when (p_filters->>'weak_topics')::boolean then m.ratio end nulls last,
     h.question_id is not null,md5(q.id::text||coalesce(token::text,'')),q.id) priority
   from public.question_bank q left join history h on h.question_id=q.id
   left join mastery m on m.u=lower(q.unit) and m.t=lower(q.topic)
   where q.is_published and q.review_status='approved' and q.programme='MYP' and q.subject='mathematics'
   and q.myp_year in ('Year 1','Year 2','Year 3','Year 4','Year 5')
   and (manual is null or q.id=any(manual))
   and (p_filters->>'myp_year' is null or q.myp_year=p_filters->>'myp_year')
   and (p_filters->>'strand' is null or q.strand=p_filters->>'strand')
   and (p_filters->>'difficulty' is null or q.difficulty=p_filters->>'difficulty')
   and (p_filters->>'topic' is null or q.topic ilike '%'||(p_filters->>'topic')||'%')
   and (not (p_filters ? 'units') or lower(q.unit) in (select lower(trim(value)) from jsonb_array_elements_text(p_filters->'units')))
   and (not (p_filters ? 'topics') or lower(q.topic) in (select lower(trim(value)) from jsonb_array_elements_text(p_filters->'topics')))
   and (nullif(trim(p_filters->>'keywords'),'') is null or q.catalogue_terms @@ plainto_tsquery('simple',p_filters->>'keywords'))
   and (not coalesce((p_filters->>'unattempted_only')::boolean,false) or h.question_id is null)
 ), buckets as (
   select row_number() over(order by marks) step,marks,(array_agg(priority order by priority))[1:p_count] ranks
   from pool where marks<=target group by marks
 ), paths(step,n,points,ranks,cost) as (
   select 0::bigint,0,0::bigint,array[]::bigint[],0::numeric
   union all
   -- For each count and subtotal retain the lowest rank cost. Later buckets
   -- are disjoint, so discarded paths cannot affect feasibility.
   (select distinct on (b.step,p.n+k,p.points+b.marks::bigint*k)
     b.step,p.n+k,p.points+b.marks::bigint*k,p.ranks||b.ranks[1:k],
     p.cost+coalesce((select sum(v) from unnest(b.ranks[1:k]) v),0)
    from paths p join buckets b on b.step=p.step+1
    cross join lateral generate_series(0,least(cardinality(b.ranks),p_count-p.n)) k
    where p.points+b.marks::bigint*k<=target
    order by 1,2,3,5,4)
 ), chosen as (
   select * from pool where target is null or priority=any(coalesce(
     (select ranks from paths where n=p_count and points=target order by step desc limit 1),'{}'::bigint[]))
   order by priority limit p_count
 )
 select (select count(*) from pool),array(select q.id from chosen c join public.question_bank q
   on q.id=c.id and q.xmin=c.version order by c.priority for share of q) into available,ids;
 if available<p_count then raise exception 'Only % eligible questions available. Adjust filters or count.',available; end if;
 if cardinality(ids)<>p_count then
   if target is not null then raise exception 'No exact paper with % questions and % marks in the current selection. Change marks or filters and retry.',p_count,target; end if;
   raise exception 'Questions changed during selection. Please retry.';
 end if;
 insert into public.practice_sessions(user_id,title,total_questions,filters,request_id,deadline_at)
 values(student,coalesce(nullif(trim(p_title),''),'My Practice Paper'),p_count,p_filters,token,clock_timestamp()+make_interval(mins=>minutes)) returning id into sid;
 insert into public.practice_session_questions(session_id,question_id,order_index)
 select sid,id,position-1 from unnest(ids) with ordinality as picked(id,position);
 return query select sid,p_count;
end $$;

create view public.completed_assessments with (security_invoker=true) as
select a.id,'admin_mock'::text as source,coalesce(t.title,'Mock exam') title,a.completed_at,
 coalesce(e.evaluation_status,'pending_review') status,
 case when e.evaluation_status='finalized' then e.final_score end earned,
 case when e.evaluation_status='finalized' and e.final_marks->>'possible' ~ '^[0-9]+([.][0-9]+)?$'
      then (e.final_marks->>'possible')::numeric end possible
from public.test_attempts a left join public.mock_tests t on t.id=a.test_id
left join lateral (select evaluation_status,final_score,final_marks from public.exam_evaluations
 where test_attempt_id=a.id and student_id=a.user_id order by created_at desc nulls last limit 1) e on true
where a.user_id=(select auth.uid()) and a.completed_at is not null
 and coalesce(a.submission_status,'submitted') in ('submitted','published','evaluated','completed')
union all
select s.id,'student_paper',s.title,s.completed_at,
 case when s.score is not null and g.complete then 'finalized' else 'pending_review' end,
 case when s.score is not null and g.complete then g.earned end,g.possible
from public.practice_sessions s left join lateral (
 select sum(r.earned) earned,sum(r.maximum) possible,
 count(distinct sq.id)=s.total_questions and bool_and(r.earned is not null) complete
 from public.practice_session_questions sq join public.practice_part_results r on r.session_question_id=sq.id
 where sq.session_id=s.id
) g on true
where s.user_id=(select auth.uid()) and s.is_completed and s.session_mode='paper';
revoke all on public.completed_assessments from public,anon,authenticated;
grant select on public.completed_assessments to authenticated;

-- The caller supplies only the owned item. Resolve every key through its parent.
create function public.study_hints(p_item uuid) returns table(component uuid,hint text)
language sql stable security definer set search_path='' as $$
 select coalesce(k.subquestion_id,k.question_id),k.hint
 from public.practice_session_questions i join public.practice_sessions s on s.id=i.session_id
 left join public.question_subquestions p on p.question_id=i.question_id
 join public.question_answer_keys k on k.question_id=i.question_id or k.subquestion_id=p.id
 where i.id=p_item and s.user_id=auth.uid() and s.session_mode='study' and nullif(trim(k.hint),'') is not null
$$;
revoke all on function public.study_hints(uuid) from public,anon;
grant execute on function public.study_hints(uuid) to authenticated;

-- Optional profile setup must never invent terms or guardian consent.
-- Preserve authenticated ownership checks independently of profile completion.
create or replace function practice_private.require_student_account() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or public.support_staff() then return new; end if;
 if tg_table_name='practice_session_questions' then
   if not exists(select from public.practice_sessions where id=new.session_id and user_id=auth.uid())
   then raise insufficient_privilege; end if;
 elsif new.user_id is distinct from auth.uid() then raise insufficient_privilege;
 end if;
 return new;
end $$;

create or replace view public.practice_review_queue with(security_invoker=true) as
 select r.session_question_id,r.part_id,r.answer,r.maximum,r.earned,r.evaluation,q.question_text,p.sub_question_text,
 k.answer_key,k.marking_rubric,r.evaluated_at,k.editor_config,coalesce(p.answer_type,q.answer_type) answer_type
 from public.practice_part_results r join public.practice_session_questions sq on sq.id=r.session_question_id
 join public.question_bank q on q.id=sq.question_id left join public.question_subquestions p on p.id=r.part_id
 left join public.question_answer_keys k on k.subquestion_id=p.id or (p.id is null and k.question_id=q.id)
 where public.has_role((select auth.uid()),'admin'::text);

create function public.practice_review_v2(p_session_question_id uuid)
returns table(part_label text,answer_key text,solution text,marking_rubric jsonb,editor_config jsonb,answer_type text,answer jsonb,earned numeric,maximum numeric)
language sql stable security definer set search_path='' as $$
 select coalesce(p.label,'main'),k.answer_key,k.solution,k.marking_rubric,k.editor_config-'evaluationNotes',
 coalesce(p.answer_type,q.answer_type),r.answer,r.earned::numeric,r.maximum::numeric
 from public.practice_session_questions i join public.practice_sessions s on s.id=i.session_id
 join public.question_bank q on q.id=i.question_id join public.practice_part_results r on r.session_question_id=i.id
 left join public.question_subquestions p on p.id=r.part_id and p.question_id=q.id
 join public.question_answer_keys k on k.subquestion_id=p.id or (p.id is null and k.question_id=q.id)
 where i.id=p_session_question_id and s.user_id=auth.uid() and (s.is_completed or
 (s.session_mode='study' and i.attempt_status in ('submitted','evaluated'))) order by p.order_index
$$;
revoke all on function public.practice_review_v2(uuid) from public,anon;
grant execute on function public.practice_review_v2(uuid) to authenticated;

-- External identifiers remain reserved even after an imported version is archived.
create table practice_private.import_ids(
 external_id text primary key, question_id uuid not null references public.question_bank(id)
);
revoke all on practice_private.import_ids from public,anon,authenticated;
create function public.import_practice_questions(p_batch uuid,p_questions jsonb)
returns integer language plpgsql security definer set search_path='' as $$
declare item jsonb; qid uuid; external text; n integer:=0;
begin
 if auth.uid() is null or not public.has_role(auth.uid(),'admin'::text) then raise insufficient_privilege; end if;
 if p_batch is null or jsonb_array_length(p_questions) is null or jsonb_array_length(p_questions) not between 1 and 500
 then raise exception 'Supply a batch ID and 1 to 500 parent questions'; end if;
 for item in select value from jsonb_array_elements(p_questions) loop
   external:=nullif(lower(trim(item->>'external_id')),'');
   if item->>'question_type'='multi_part' and external is null then raise exception 'Multipart imports require external_id'; end if;
   qid:=public.save_bank_question(item,null,p_batch);
   if external is not null then insert into practice_private.import_ids values(external,qid); end if;
   n:=n+1;
 end loop;
 return n;
end $$;
revoke all on function public.import_practice_questions(uuid,jsonb) from public,anon;
grant execute on function public.import_practice_questions(uuid,jsonb) to authenticated;

create or replace function public.start_single_question_attempt(p_question_id uuid)
returns table(session_id uuid,session_question_id uuid,attempt_status text,saved_answer text,time_spent_seconds integer)
language plpgsql security definer set search_path='' as $$
declare student uuid:=auth.uid(); sid uuid; sqid uuid; title text;
begin
 if student is null then raise insufficient_privilege; end if;
 perform pg_advisory_xact_lock(hashtextextended(student::text||p_question_id::text,0));
 select topic into strict title from public.question_bank where id=p_question_id and is_published and review_status='approved'
 and programme='MYP' and subject='mathematics' and myp_year is not null for share;
 return query select s.id,sq.id,sq.attempt_status,sq.student_answer,sq.time_spent_seconds
 from public.practice_sessions s join public.practice_session_questions sq on s.id=sq.session_id
 where s.user_id=student and s.session_mode='study' and not s.is_completed and sq.question_id=p_question_id and sq.attempt_status in ('draft','unattempted')
 order by s.created_at desc limit 1;
 if found then return; end if;
 insert into public.practice_sessions(user_id,title,total_questions,session_mode) values(student,title,1,'study') returning id into sid;
 insert into public.practice_session_questions(session_id,question_id) values(sid,p_question_id) returning id into sqid;
 return query select sid,sqid,'unattempted'::text,null::text,0;
end $$;

create or replace function practice_private.check_publication() returns trigger language plpgsql set search_path='' as $$
declare item record; n int:=0; total int:=0;
begin
 if not new.is_published then return null; end if;
 for item in
 select new.marks as marks,new.answer_type as kind,new.answer_config as config,k.answer_key as key
 from (values(1)) x(i) left join public.question_answer_keys k on k.question_id=new.id where new.question_type='single'
 union all select p.marks,p.answer_type,p.answer_config,k.answer_key from public.question_subquestions p
 left join public.question_answer_keys k on k.subquestion_id=p.id where p.question_id=new.id and new.question_type='multi_part'
 loop
   if nullif(trim(item.key),'') is null then raise exception 'Each published answer needs a marking key'; end if;
   if item.kind='multiple_choice' and coalesce(item.config->>'mode','single')<>'multiple' and (jsonb_array_length(coalesce(item.config->'options','[]'))<2 or
      not exists(select from jsonb_array_elements(item.config->'options') o where o->>'id'=item.key)) then
     raise exception 'Choose a valid correct option'; end if;
   n:=n+1; total:=total+item.marks;
 end loop;
 if n=0 or new.marks<>total then raise exception 'Question and part marks must reconcile'; end if;
 return null;
end $$;

create or replace function practice_private.grade(sqid uuid,response text) returns void language plpgsql set search_path='' as $$
declare
 sq public.practice_session_questions; q public.question_bank; item record; answers jsonb; val jsonb;
 left_poly jsonb; right_poly jsonb; submitted text; earned integer; total integer; pending boolean;
begin
 select * into strict sq from public.practice_session_questions where id=sqid for update;
 if sq.attempt_status in ('submitted','evaluated') then raise exception 'Answer already submitted'; end if;
 select * into strict q from public.question_bank where id=sq.question_id;
 begin answers:=response::jsonb; exception when invalid_text_representation then answers:=to_jsonb(response); end;
 if q.question_type='multi_part' and answers is not null then
   if jsonb_typeof(answers)<>'object' then raise exception 'Expected answers keyed by part ID'; end if;
   if exists(select from jsonb_object_keys(answers) k where not exists
      (select from public.question_subquestions p where p.question_id=q.id and p.id::text=k)) then raise exception 'Unknown part'; end if;
 end if;
 for item in
   select q.id,q.answer_type,q.marks,q.answer_config,k.answer_key from (values(1)) x(i)
   left join public.question_answer_keys k on k.question_id=q.id where q.question_type='single'
   union all select p.id,p.answer_type,p.marks,p.answer_config,k.answer_key from public.question_subquestions p
   left join public.question_answer_keys k on k.subquestion_id=p.id where p.question_id=q.id and q.question_type='multi_part'
 loop
   val:=case when q.question_type='multi_part' or answers ? item.id::text then answers->item.id::text else answers end;
   submitted:=trim(val #>> '{}'); earned:=null;
   if submitted is null or submitted='' then earned:=0;
   elsif item.answer_type='multiple_choice' and item.answer_config->>'mode'='multiple' then
     earned:=case when jsonb_typeof(val)<>'array' then 0
       when (select jsonb_agg(v order by v) from jsonb_array_elements(val) v)=
            (select jsonb_agg(v order by v) from jsonb_array_elements(item.answer_key::jsonb) v)
       then item.marks else 0 end;
   elsif item.answer_type='multiple_choice' and nullif(item.answer_key,'') is not null then
     earned:=case when submitted=item.answer_key then item.marks else 0 end;
   elsif item.answer_type in ('short_answer','numeric','text_equation') and
     submitted ~ '^[+-]?[0-9]{1,100}([.][0-9]{1,100})?$' and item.answer_key ~ '^[+-]?[0-9]{1,100}([.][0-9]{1,100})?$' then
     earned:=case when abs(submitted::numeric-item.answer_key::numeric)<=coalesce((item.answer_config->>'tolerance')::numeric,0)
       then item.marks else 0 end;
   elsif item.answer_type='text_equation' then
     left_poly:=practice_private.polynomial(submitted); right_poly:=practice_private.polynomial(item.answer_key);
     if left_poly is not null and right_poly is not null then earned:=case when left_poly=right_poly then item.marks else 0 end; end if;
   end if;
   insert into public.practice_part_results(session_question_id,part_id,answer,maximum,earned,evaluation,evaluated_at)
   values(sqid,item.id,val,item.marks,earned,case when earned is null then 'pending' else 'automatic' end,
      case when earned is not null then now() end);
 end loop;
 select sum(r.earned),bool_or(r.earned is null) into total,pending from public.practice_part_results r where r.session_question_id=sqid;
 update public.practice_session_questions set student_answer=response,marks_earned=case when not pending then total end,
 is_correct=case when not pending then total=q.marks end,attempt_status=case when pending then 'submitted' else 'evaluated' end,
 evaluated_at=case when not pending then now() end where id=sqid;
end $$;

create or replace function practice_private.capture_prompt(qid uuid) returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('id',q.id,'question_text',q.question_text,'image_url',q.image_url,'strand',q.strand,
 'unit',q.unit,'keywords',q.keywords,'topic',q.topic,'subtopic',q.subtopic,'myp_year',q.myp_year,'difficulty',q.difficulty,'marks',q.marks,'question_type',q.question_type,
 'answer_type',q.answer_type,'answer_config',q.answer_config,'parts',coalesce((select jsonb_agg(jsonb_build_object(
 'id',p.id,'tags',p.tags,'label',p.label,'sub_question_text',p.sub_question_text,'sub_question_image_url',p.sub_question_image_url,
 'marks',p.marks,'answer_type',p.answer_type,'answer_block_config',p.answer_config||jsonb_build_object('type',p.answer_type))
 order by p.order_index) from public.question_subquestions p where p.question_id=q.id),'[]'::jsonb))
 from public.question_bank q where q.id=qid
$$;
