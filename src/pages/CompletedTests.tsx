import { useEffect, useRef, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { toast } from 'sonner';
import Header from '@/components/Header';
import { Button } from '@/components/ui/button';
import { supabase } from '@/integrations/supabase/client';
import type { Database } from '@/integrations/supabase/types';
import { useStudentAuth } from '@/hooks/useStudentAuth';

type Result = Database['public']['Views']['completed_assessments']['Row'];
const size = 20;

function grade(row: Result) {
  if (row.status !== 'finalized') return 'Pending review';
  if (row.earned == null || !row.possible) return 'Final marks unavailable';
  return row.earned + ' / ' + row.possible + ' (' + Math.round(100 * row.earned / row.possible) + '%)';
}

export default function CompletedTests() {
  const { user } = useStudentAuth();
  const navigate = useNavigate();
  const [page,setPage] = useState(0);
  const [rows,setRows] = useState<Result[] | null>(null);
  const [failed,setFailed] = useState(false);
  const [busy,setBusy] = useState(false);
  const tokens = useRef(new Map<string,string>());
  useEffect(() => {
    let current = true;
    setRows(null);
    setFailed(false);
    if (!user) return;
    supabase.from('completed_assessments').select('*')
      .order('completed_at',{ascending:false,nullsFirst:false}).order('source').order('id')
      .range(page*size,page*size+size).then(({data,error})=>{
        if (current) { setFailed(Boolean(error)); setRows(data ?? []); }
      });
    return () => { current=false; };
  },[page,user?.id]);

  async function repeat(row: Result) {
    setBusy(true);
    try {
      const items = await supabase.from('practice_session_questions').select('question_id')
        .eq('session_id',row.id).order('order_index');
      if (items.error) throw items.error;
      const ids = items.data.map(i=>i.question_id);
      const token = tokens.current.get(row.id) ?? crypto.randomUUID();
      tokens.current.set(row.id,token);
      const result = await supabase.rpc('generate_practice_session',{
        p_title:row.title,p_count:ids.length,p_filters:{question_ids:ids,request_id:token}
      });
      if (result.error) throw result.error;
      tokens.current.delete(row.id);
      navigate('/practice/session/'+result.data[0].session_id);
    } catch (error) { toast.error((error as Error).message); }
    finally { setBusy(false); }
  }

  return <><Header/><main className="mx-auto max-w-4xl space-y-5 px-4 py-10">
    <h1 className="text-3xl font-bold">Completed Tests</h1>
    <p role="status">{failed ? 'Could not load tests. Please reload.' : !rows ? 'Loading tests…' : !rows.length ? 'No completed tests here yet.' : ''}</p>
    {rows?.slice(0,size).map(row=>{
      const paper=row.source==='student_paper';
      return <article key={row.source+row.id} className="rounded-xl border p-5 space-y-2">
        <p className="text-sm text-muted-foreground">{paper?'Student paper':'Admin mock'} · {row.completed_at && new Date(row.completed_at).toLocaleString()}</p>
        <h2 className="break-words text-xl font-semibold">{row.title}</h2>
        <p>{grade(row)}</p>
        <div className="flex flex-wrap gap-2">
          <Button asChild><Link to={(paper?'/practice/session/':'/mock-exams/results/')+row.id}>Review</Link></Button>
          {paper && <Button variant="outline" disabled={busy} onClick={()=>repeat(row)}>Re-practise</Button>}
        </div>
      </article>;
    })}
    <nav aria-label="Completed tests pages" className="flex gap-2">
      <Button disabled={!page} onClick={()=>setPage(page-1)}>Previous</Button>
      <Button disabled={!rows || rows.length<=size} onClick={()=>setPage(page+1)}>Next</Button>
    </nav>
  </main></>;
}
