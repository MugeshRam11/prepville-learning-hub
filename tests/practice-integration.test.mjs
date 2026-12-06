import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile,readdir} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';

test('Practice migrations, authoring, student ownership, evaluation and 10k catalogue', async t => {
  const db = new PGlite();
  t.after(() => db.close());
  const row = async (sql,params=[]) => (await db.query(sql,params)).rows[0];
  const as = async (role,id='') => {
    await db.exec('reset role; set role ' + role);
    await db.query("select set_config('request.jwt.claim.sub',$1,false)",[id]);
  };
  await db.exec(await readFile(new URL('./fixtures/practice-baseline.sql',import.meta.url),'utf8'));
  for(const file of (await readdir('supabase/migrations')).filter(f=>f>='20260808').sort()) {
    try {
      const migration=await readFile('supabase/migrations/'+file,'utf8');
      if(file.endsWith('_practice_v2.sql') || file.endsWith('_shared_attempt_sync.sql')){
        const relation=file.endsWith('_practice_v2.sql')?'public.completed_assessments':'practice_private.mock_runs';
        const before=await row('select count(*) n from question_bank');
        await db.exec('begin');
        await db.exec(migration);
        await db.exec('rollback');
        assert.equal((await row("select to_regclass($1) v",[relation])).v,null);
        assert.deepEqual(await row('select count(*) n from question_bank'),before);
      }
      await db.exec(migration);
    }
    catch(error) { throw new Error(file+': '+error.message,{cause:error}); }
  }
  const admin=randomUUID(),student=randomUUID(),other=randomUUID();
  const scrubbed=await row(`select practice_private.prompt_config('{"zones":[{"id":"z","answer":"private"}],"answers":{"z":"a"},"hint":"private"}') prompt`);
  assert.deepEqual(scrubbed.prompt,{zones:[{id:'z'}]});
  await db.query('insert into auth.users values ($1),($2),($3)',[admin,student,other]);
  await db.query("insert into user_roles values ($1,'admin')",[admin]);
  await db.query("insert into student_accounts(user_id,myp_year,completed_at) values($1,3,now()),($2,3,now())",[student,other]);
  assert.equal((await row("select count(*) n from question_bank where myp_year is null and not is_published")).n,1);
  await as('authenticated',admin);
  const input={programme:'MYP',subject:'mathematics',myp_year:'Year 3',strand:'Algebra',topic:'Linear equations',
    difficulty:'medium',question_type:'single',question_text:'Find x',marks:2,answer_type:'short_answer',answer_key:'4',
    unit:'Unit 2',keywords:[' Balance ','inverse','balance'],hint:'Keep both sides equal',solution:'Divide by two',is_published:true,review_status:'approved'};
  const save=async (q,id=null,batch=null)=>(await row('select save_bank_question($1,$2,$3) id',[JSON.stringify(q),id,batch])).id;
  const id=await save(input);
  await save({...input,question_text:'Find the value of x'},id);
  const mock=randomUUID(),mockQuestion=randomUUID();
  await db.query('insert into mock_tests values($1,true)',[mock]);
  await db.query("insert into mock_questions(id,mock_test_id,question_text,answer_key) values($1,$2,'Mock prompt','Protected')",[mockQuestion,mock]);
  const batch=randomUUID();
  await save({...input,question_text:'Imported'},null,batch);
  await assert.rejects(save({...input,question_text:'Imported'},null,batch),/Duplicate/);
  const part={label:'a',tags:['Substitution'],marks:1,answer_type:'short_answer',sub_question_text:'Solve',answer_key:'3'};
  const multi={...input,question_type:'multi_part',subquestions:[part,{...part,label:'b',answer_type:'working_box'}]};
  await assert.rejects(save({...multi,marks:3}),/sum/);
  assert.equal((await row('select count(*) n from question_bank')).n,3);
  const multiId=await save(multi);
  const parts=(await db.query('select id from question_subquestions where question_id=$1 order by order_index',[multiId])).rows;
  const create=async (n,filters)=>(await row("select * from generate_practice_session('Paper',$1,$2)",[n,JSON.stringify(filters)])).session_id;
  await as('postgres');
  await db.exec("insert into question_bank(programme,topic,question_text,myp_year) values('DP','Unreleased','Restricted','Year 5')");
  await as('anon');
  await assert.rejects(save(input));
  for(const sql of ['insert into question_bank default values','update question_bank set marks=999','delete from question_bank']){
    try { assert.equal((await db.query(sql)).affectedRows,0); }
    catch(error){assert.equal(error.code,'42501');}
  }
  await as('authenticated',student);
  assert.equal((await row('select count(*) n from question_answer_keys')).n,0);
  assert.equal((await row('select count(*) n from question_bank')).n,2);
  assert.equal((await row('select count(*) n from mock_questions')).n,0);
  const delivered=(await row('select student_mock_prompts(array[$1::uuid]) as q',[mock])).q;
  assert.equal(delivered.question_text,'Mock prompt');
  assert.equal(delivered.answer_key,undefined);
  await assert.rejects(save(input));
  await assert.rejects(db.query("insert into user_roles values($1,'admin')",[student]));
  await assert.rejects(create(50,{}),/Only 2/);
  await assert.rejects(create(2,{question_ids:[id,id]}),/unique/);
  assert.equal((await row("select count(*) n from practice_catalogue where unit='Unit 2' and search_document @@ plainto_tsquery('simple','balance inverse')")).n,2);
  await assert.rejects(create(2,{target_marks:5}),/No exact/);
  assert.equal((await row("select id from practice_catalogue where search_document @@ plainto_tsquery('simple','substitution')")).id,multiId);
  const filters={target_marks:4,question_ids:[id,multiId],request_id:randomUUID()};
  const paper=await create(2,filters);
  assert.equal(await create(2,filters),paper);
  const qs=(await db.query('select id,question_id from practice_session_questions where session_id=$1 order by order_index',[paper])).rows;
  assert.deepEqual(qs.map(q=>q.question_id),[id,multiId]);
  const hints=key=>row('select * from study_hints($1)',[key]);
  assert.equal(await hints(qs[0].id),undefined);
  const solution=key=>row('select * from get_practice_question_solution($1)',[key]);
  const draft=(key,value)=>row('select save_practice_draft_answer($1,$2,2)',[key,value]);
  await assert.rejects(solution(qs[0].id));
  await assert.rejects(db.query("update practice_sessions set score=100"));
  await assert.rejects(db.query("update practice_session_questions set attempt_status='submitted'"));
  await draft(qs[0].id,'4');
  const working=String.raw`\frac{x}{2}`;
  await draft(qs[1].id,JSON.stringify({[parts[0].id]:'3',[parts[1].id]:working}));
  await as('authenticated',other);
  assert.equal((await row('select count(*) n from practice_sessions')).n,0);
  await assert.rejects(draft(qs[0].id,'7'));
  await as('authenticated',student);
  const complete=key=>row('select * from complete_practice_session($1)',[key]);
  assert.equal((await complete(paper)).score,null);
  assert.equal((await complete(paper)).score,null);
  assert.equal((await row('select status from completed_assessments where id=$1',[paper])).status,'pending_review');
  assert.equal((await solution(qs[0].id)).answer_key,'4');
  assert.equal((await row('select earned from practice_part_results where session_question_id=$1',[qs[0].id])).earned,2);
  assert.equal((await row('select answer from practice_part_results where part_id=$1',[parts[1].id])).answer,working);
  await assert.rejects(draft(qs[0].id,'9'));
  const start=()=>row('select * from start_single_question_attempt($1)',[id]);
  const study=await start();
  assert.equal((await start()).session_id,study.session_id);
  assert.equal((await hints(study.session_question_id)).hint,input.hint);
  await as('authenticated',other);
  assert.equal(await hints(study.session_question_id),undefined);
  assert.equal(await row('select * from completed_assessments'),undefined);
  await as('authenticated',student);
  const submit=()=>row("select * from submit_practice_question_answer($1,'4',1)",[study.session_question_id]);
  assert.equal((await submit()).is_correct,true);
  await assert.rejects(submit());
  assert.notEqual((await start()).session_id,study.session_id);
  assert.equal((await complete(study.session_id)).score,'100.00');
  await as('authenticated',admin);
  await row("select review_practice_part($1,$2,1)",[qs[1].id,parts[1].id]);
  assert.equal((await row("select score from practice_sessions where id=$1",[paper])).score,'100.00');
  await db.query("update question_bank set is_published=false,review_status='archived' where id=$1",[id]);
  await as('authenticated',student);
  assert.equal((await row('select count(*) n from question_bank where id=$1',[id])).n,0);
  assert.equal((await row('select prompt from practice_session_questions where id=$1',[qs[0].id])).prompt.question_text,'Find the value of x');
  await as('authenticated',admin);
  const revised=await save({...input,question_text:'Revised prompt'},id);
  assert.notEqual(revised,id);
  assert.equal((await row('select question_text from question_bank where id=$1',[id])).question_text,'Find the value of x');
  const algebra=await save({...input,question_text:'Simplify',answer_type:'text_equation',answer_key:'2x^{2}+1'});
  const choice=await save({...input,question_text:'Choose',answer_type:'multiple_choice',answer_config:{options:[{id:'A',content:'four'},{id:'B',content:'five'}]},answer_key:'A'});
  const tolerance=await save({...input,answer_config:{tolerance:0.05}});
  await assert.rejects(save({...input,answer_key:''}),/marking key/);
  await as('authenticated',student);
  for (const [key,answer] of [[algebra,'1+x^2+x^2'],[choice,'A'],[tolerance,'4.04']]) {
    const attempt=await row('select * from start_single_question_attempt($1)',[key]);
    assert.equal((await row('select * from submit_practice_question_answer($1,$2,0)',[attempt.session_question_id,answer])).is_correct,true);
  }
  await assert.rejects(db.query('select review_practice_part($1,$2,1)',[qs[1].id,parts[1].id]));
  const run=(await row('select open_mock_run($1) r',[mock])).r;
  await row('select save_mock_draft($1,$2)',[run.id,JSON.stringify([{questionId:mockQuestion,content:'3',awarded_mark:999}])]);
  assert.equal((await row('select open_mock_run($1) r',[mock])).r.answers[0].content,'3');
  await as('authenticated',other);
  await assert.rejects(row('select finish_mock_run($1)',[run.id]));
  await as('authenticated',student);
  await assert.rejects(db.query("insert into test_attempts(id,user_id,test_id,score) values($1,$2,$3,999)",[randomUUID(),student,mock]));
  for(let i=0;i<2;i++) assert.equal((await row('select finish_mock_run($1) id',[run.id])).id,run.id);
  await assert.rejects(row("select save_mock_draft($1,'[]')",[run.id]));
  const receipt=await row('select * from test_attempts where id=$1',[run.id]);
  assert.equal(receipt.score,0);
  assert.equal(receipt.answers[0].awarded_mark,undefined);
  assert.equal((await db.query("update exam_evaluations set final_score=999 returning *")).rows.length,0);
  assert.equal((await row("select status from completed_assessments where source='admin_mock'")).status,'pending_review');
  await as('postgres');
  await db.exec("begin; insert into question_bank(myp_year,unit,keywords,difficulty,topic,question_text,is_published,review_status) select 'Year 2','Number sense',array['ratio','proportion'],'medium','Fractions','Synthetic '||i,true,'approved' from generate_series(1,10000) i; insert into question_answer_keys(question_id,answer_key) select id,'1' from question_bank where topic='Fractions'; commit; analyze question_bank");
  await as('authenticated',student);
  assert.equal((await row('select earned::int from completed_assessments where id=$1',[paper])).earned,4);
  for (const n of [13,15,30]) {
    const sid=await create(n,{topic:'Fractions',target_marks:n});
    assert.equal((await row('select count(distinct question_id) n from practice_session_questions where session_id=$1',[sid])).n,n);
  }
  const timer=performance.now();
  const large=await create(50,{topic:'Fractions'});
  t.diagnostic('50-question generation ms '+(performance.now()-timer).toFixed(1));
  assert.equal((await row('select count(distinct question_id) n from practice_session_questions where session_id=$1',[large])).n,50);
  const query="select id,count(*) over() as total from practice_catalogue where myp_year='Year 2' and unit='Number sense' and difficulty='medium' and search_document @@ plainto_tsquery('simple','ratio proportion') and attempt_status='unattempted' order by created_at desc,id offset 120 limit 12";
  const page=(await db.query(query)).rows;
  assert.equal(page.length,12); assert.equal(page[0].total,10000);
  assert.equal((await row("select count(*) n from practice_catalogue where is_correct=true and myp_year='Year 3' and strand='Algebra' and topic='Linear equations'")).n,4);
  assert.equal((await row("select count(*) n from practice_catalogue where is_correct=false")).n,0);
  await as('authenticated',other);
  assert.equal((await row("select count(*) n from practice_catalogue where attempt_status<>'unattempted'")).n,0);
  await as('authenticated',student);
  await as('authenticated',admin);
  const editor_config={mode:'2d',canvas:{xMin:-5,xMax:5,yMin:-5,yMax:5,gridStep:1,showNumbers:true,showAxisLabels:true},
    allowedTools:['point'],expectedAnswer:{points:[{id:'p',x:2,y:3}],lines:[]},evaluationNotes:'private-note'};
  const graph={...input,answer_type:'graph_plot',marks:3,editor_config,answer_key:'private-key'};
  await assert.rejects(save({...graph,editor_config:undefined}),/axes/);
  await assert.rejects(save({...graph,editor_config:{...editor_config,canvas:{...editor_config.canvas,answer:'leak'}}}),/display/);
  const graphId=await save(graph);
  const mixed=await save({...multi,marks:5,subquestions:[{...part,marks:2},{...part,label:'b',marks:3,answer_type:'graph_plot',editor_config}]});
  assert.equal((await row('select editor_config from question_answer_keys where question_id=$1',[graphId])).editor_config.evaluationNotes,'private-note');
  await as('authenticated',student);
  const exact=await create(2,{units:['unit 2'],keywords:'inverse balance',target_marks:8});
  const prompts=(await db.query('select id,question_id,prompt from practice_session_questions where session_id=$1',[exact])).rows;
  assert.deepEqual(new Set(prompts.map(p=>p.question_id)),new Set([graphId,mixed]));
  assert.doesNotMatch(JSON.stringify(prompts),/expectedAnswer|private-note|private-key|Keep both sides equal/);
  const graphItem=prompts.find(p=>p.question_id===graphId);
  assert.deepEqual(graphItem.prompt.answer_config.canvas,editor_config.canvas);
  await draft(graphItem.id,JSON.stringify({points:[],awarded_mark:3}));
  assert.equal((await complete(exact)).score,null);
  const review=item=>row('select * from practice_review_v2($1)',[item]);
  assert.deepEqual((await review(graphItem.id)).editor_config.expectedAnswer,editor_config.expectedAnswer);
  await as('authenticated',other);
  assert.equal(await review(graphItem.id),undefined);
  await as('authenticated',admin);
  const items=[{id:'a',content:'First'},{id:'b',content:'Second'}];
  const zone={id:'z',x:5,y:5,width:20,height:20};
  const imageUrl='https://example.test/diagram.png';
  const configs={
    drag_drop:{sourceItems:items,targetItems:items,correctMatches:{a:'b',b:'a'}},
    arrange_order:{items,correctOrder:['b','a']},
    image_drop:{imageUrl,zones:[zone],elements:items,answers:{z:'a'}},
    image_fill_blanks:{imageUrl,zones:[{...zone,inputMode:'text',expectedAnswers:[{value:'private-key'}]}]},
    venn_drag:{draggables:[{id:'a',label:'1'}],correct_answer:{outside:['a']}}
  };
  const multiple=await save({...input,answer_type:'multiple_choice',editor_config:{mode:'multiple',options:items,correctOptionIds:['a','b']}});
  await as('authenticated',student);
  const mc=await row('select * from start_single_question_attempt($1)',[multiple]);
  const visible=await row('select prompt from practice_session_questions where id=$1',[mc.session_question_id]);
  assert.equal(visible.prompt.answer_config.correctOptionIds,undefined);
  assert.equal((await row('select * from submit_practice_question_answer($1,$2,0)',[mc.session_question_id,'["b","a"]'])).is_correct,true);
  await as('authenticated',admin);
  const selected=[];
  for(const [answer_type,config] of Object.entries(configs)){
    const fields={answer_type,editor_config:config,answer_key:'private-key'};
    selected.push(await save({...input,...fields}),await save({...multi,subquestions:[{...part,...fields,marks:2}]}));
  }
  for(const n of [3,4]) selected.push(await save({...multi,marks:n,subquestions:Array.from({length:n},(_,i)=>({...part,label:String(i+1)}))}));
  const weighted=await save({...multi,topic:'Weak unit',marks:10,subquestions:[{...part,marks:2},{...part,label:'b',marks:3},{...part,label:'c',marks:5,answer_type:'working_box'}]});
  const unseen=await save({...input,topic:'Weak unit'});
  await as('authenticated',student);
  const bundle=await create(selected.length,{question_ids:selected});
  const frozen=(await db.query('select id,prompt from practice_session_questions where session_id=$1',[bundle])).rows;
  assert.equal(frozen.length,selected.length);
  assert.doesNotMatch(JSON.stringify(frozen),/private-key|correctMatches|correctOrder|expectedAnswers|correct_answer|"answers"/);
  assert.equal(await review(frozen[0].id),undefined);
  const weightedPaper=await create(1,{question_ids:[weighted]});
  const item=await row('select id,prompt from practice_session_questions where session_id=$1',[weightedPaper]);
  const [a,b,c]=item.prompt.parts;
  await draft(item.id,JSON.stringify({[a.id]:'3',[b.id]:'0',[c.id]:'working'}));
  assert.equal((await complete(weightedPaper)).score,null);
  await as('authenticated',admin);
  await row('select review_practice_part($1,$2,4)',[item.id,c.id]);
  await as('authenticated',student);
  const result=await row('select * from completed_assessments where id=$1',[weightedPaper]);
  assert.equal(Number(result.earned),6);
  assert.equal(Number(result.possible),10);
  const focused=await create(1,{weak_topics:true,units:['Unit 2'],unattempted_only:true});
  assert.equal((await row('select question_id from practice_session_questions where session_id=$1',[focused])).question_id,unseen);
  await as('authenticated',admin);
  for(let i=0;i<40;i++) await save({...input,topic:'Exact inventory',question_text:'Budget '+i,marks:2});
  await as('authenticated',student);
  const budget={topics:['Exact inventory'],target_marks:30};
  const fifteen=await create(15,budget);
  assert.deepEqual(await row("select count(distinct question_id)::int n,sum((prompt->>'marks')::int)::int marks from practice_session_questions where session_id=$1",[fifteen]),{n:15,marks:30});
  await assert.rejects(create(15,{...budget,target_marks:31}),/No exact/);
  await assert.rejects(create(50,{topics:budget.topics}),/Only 40/);
  const timed=await create(1,{question_ids:[unseen],minutes:5});
  const timedItem=await row('select id from practice_session_questions where session_id=$1',[timed]);
  assert.ok((await row('select deadline_at from practice_sessions where id=$1',[timed])).deadline_at);
  await draft(timedItem.id,'4');
  await as('postgres');
  await db.query("update practice_sessions set deadline_at=now()-interval '1 minute' where id=$1",[timed]);
  await as('authenticated',student);
  await assert.rejects(draft(timedItem.id,'0'),/deadline passed/);
  assert.equal((await complete(timed)).score,'100.00');
  const batchImport=items=>row('select import_practice_questions($1,$2) n',[randomUUID(),JSON.stringify(items)]);
  const csv={...multi,external_id:'group-42',question_text:'Grouped CSV'};
  await assert.rejects(batchImport([csv]));
  await as('authenticated',admin);
  await assert.rejects(batchImport([csv,{...csv,question_text:'Collision'}]));
  assert.equal((await row("select count(*) n from question_bank where question_text='Grouped CSV'")).n,0);
  assert.equal((await batchImport([csv])).n,1);
  await as('authenticated',student);
  const plan=await db.query('explain (analyze,buffers) '+query);
  t.diagnostic(plan.rows.map(r=>r['QUERY PLAN']).join('\n'));
});
