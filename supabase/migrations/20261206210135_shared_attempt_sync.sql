-- Mock-specific persistence behind the shared exam draft and submission lifecycle.
-- Existing attempts and evaluations keep their original IDs.
create table practice_private.mock_runs(
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null references auth.users(id),
 test_id uuid not null references public.mock_tests(id),
 started_at timestamptz not null default clock_timestamp(),
 deadline_at timestamptz not null,
 answers jsonb not null default '[]',
 submitted_at timestamptz
);
create unique index one_open_mock_run on practice_private.mock_runs(owner_id,test_id) where submitted_at is null;
revoke all on practice_private.mock_runs from public,anon,authenticated;

-- Restrictive policies also constrain surviving permissive legacy policies.
do $$
declare t text; owner_col text;
begin
 foreach t in array array['test_attempts','exam_evaluations'] loop
   owner_col:=case when t='test_attempts' then 'user_id' else 'student_id' end;
   execute format('alter table public.%I enable row level security',t);
   execute format('revoke all on public.%I from public,anon',t);
   execute format('revoke truncate,trigger,references on public.%I from authenticated',t);
   execute format('grant select,insert,update,delete on public.%I to authenticated',t);
   execute format('create policy v2_staff on public.%I for all to authenticated using(public.has_role((select auth.uid()),''admin''::text)) with check(public.has_role((select auth.uid()),''admin''::text))',t);
   execute format('create policy v2_read on public.%I for select to authenticated using (%I=(select auth.uid()))',t,owner_col);
   execute format('create policy v2_read_boundary on public.%I as restrictive for select to authenticated using (public.has_role((select auth.uid()),''admin''::text) or (%I=(select auth.uid()) %s))',t,owner_col,
     case when t='exam_evaluations' then 'and evaluation_status=''finalized''' else '' end);
   execute format('create policy v2_insert on public.%I as restrictive for insert to authenticated with check(public.has_role((select auth.uid()),''admin''::text))',t);
   execute format('create policy v2_update on public.%I as restrictive for update to authenticated using(public.has_role((select auth.uid()),''admin''::text)) with check(public.has_role((select auth.uid()),''admin''::text))',t);
   execute format('create policy v2_delete on public.%I as restrictive for delete to authenticated using(public.has_role((select auth.uid()),''admin''::text))',t);
 end loop;
end $$;

create function public.open_mock_run(p_test uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); minutes int; r practice_private.mock_runs;
begin
 if u is null then raise insufficient_privilege; end if;
 select coalesce(time_limit_minutes,120) into strict minutes from public.mock_tests
 where id=p_test and is_published and not coalesce(is_archived,false);
 perform pg_advisory_xact_lock(hashtextextended(u::text||p_test::text,0));
 select * into r from practice_private.mock_runs where owner_id=u and test_id=p_test and submitted_at is null;
 if not found then
   insert into practice_private.mock_runs(owner_id,test_id,deadline_at)
   values(u,p_test,clock_timestamp()+make_interval(mins=>greatest(1,minutes))) returning * into r;
 end if;
 return jsonb_build_object('id',r.id,'owner_id',u,'deadline_at',r.deadline_at,'answers',r.answers);
end $$;

create function public.save_mock_draft(p_run uuid,p_answers jsonb) returns boolean
language plpgsql security definer set search_path='' as $$
declare r practice_private.mock_runs;
begin
 if auth.uid() is null then raise insufficient_privilege; end if;
 select * into strict r from practice_private.mock_runs where id=p_run and owner_id=auth.uid() and submitted_at is null for update;
 if r.deadline_at<=clock_timestamp() then raise exception 'Paper deadline passed. Only previously synced answers can be submitted.'; end if;
 if jsonb_typeof(p_answers) is distinct from 'array' or octet_length(p_answers::text)>4194304 then raise exception 'Invalid answer payload'; end if;
 if exists(select from jsonb_array_elements(p_answers) a where not exists(
   select from public.mock_questions q where q.mock_test_id=r.test_id and q.id::text=a->>'questionId'
   and (a->>'subQuestionId' is null or exists(select from public.mock_sub_questions p where p.question_id=q.id and p.id::text=a->>'subQuestionId'))))
 then raise exception 'Unknown question or part'; end if;
 update practice_private.mock_runs set answers=(select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
   'questionId',a->>'questionId','subQuestionId',a->>'subQuestionId','content',a->'content',
   'answerType',a->>'answerType','timestamp',a->>'timestamp','wordCount',a->'wordCount'))),'[]')
   from jsonb_array_elements(p_answers) a) where id=p_run;
 return true;
end $$;

create function public.finish_mock_run(p_run uuid) returns uuid
language plpgsql security definer set search_path='' as $$
declare r practice_private.mock_runs; finished timestamptz; n integer;
begin
 if auth.uid() is null then raise insufficient_privilege; end if;
 select * into strict r from practice_private.mock_runs where id=p_run and owner_id=auth.uid() for update;
 if r.submitted_at is not null then return r.id; end if;
 finished:=clock_timestamp();
 select count(*) into n from public.mock_questions where mock_test_id=r.test_id;
 if n=0 then raise exception 'Mock has no questions'; end if;
 insert into public.test_attempts(id,user_id,test_id,answers,score,total_questions,time_taken_seconds,completed_at,submission_status)
 values(r.id,r.owner_id,r.test_id,r.answers,0,n,greatest(0,extract(epoch from least(finished,r.deadline_at)-r.started_at)::int),finished,'submitted');
 insert into public.exam_evaluations(test_attempt_id,student_id,test_id,evaluation_status)
 values(r.id,r.owner_id,r.test_id,'pending_review');
 update practice_private.mock_runs set submitted_at=finished where id=r.id;
 return r.id;
end $$;
revoke all on function public.open_mock_run(uuid),public.save_mock_draft(uuid,jsonb),public.finish_mock_run(uuid) from public,anon;
grant execute on function public.open_mock_run(uuid),public.save_mock_draft(uuid,jsonb),public.finish_mock_run(uuid) to authenticated;

-- Legacy image-drop mappings use the plain answers property.
create or replace function practice_private.prompt_config(value jsonb) returns jsonb language plpgsql immutable set search_path='' as $$
declare result jsonb;
begin
 if jsonb_typeof(value)='string' and left(trim(value #>> '{}'),1) in ('{','[') then
   begin return practice_private.prompt_config((value #>> '{}')::jsonb);
   exception when invalid_text_representation then return null; end;
 elsif jsonb_typeof(value)='object' then
   select coalesce(jsonb_object_agg(k,practice_private.prompt_config(v)),'{}') into result from jsonb_each(value) e(k,v)
   where k !~* '(^answers?$|^hints?$|correct|solution|answerkey|answer_key|expected|rubric|explanation|evaluationnotes|acceptedformats)';
   return result;
 elsif jsonb_typeof(value)='array' then
   select coalesce(jsonb_agg(practice_private.prompt_config(v) order by pos),'[]') into result
   from jsonb_array_elements(value) with ordinality e(v,pos);
   return result;
 end if;
 return value;
end $$;
