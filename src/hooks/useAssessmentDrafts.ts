import {useCallback,useEffect,useRef,useState} from 'react';
import {toast} from 'sonner';

type Draft={answer:string;seconds:number};

// Both sources keep unsent edits until the server acknowledges that exact revision.
export function useAssessmentDrafts(write:(id:string,draft:Draft)=>Promise<void>){
  const writer=useRef(write);
  writer.current=write;
  const cachePrefix=useRef('');
  const dirty=useRef(new Map<string,Draft>());
  const saving=useRef<Promise<void>|null>(null);
  const timer=useRef<ReturnType<typeof setTimeout>>();
  const [isSaving,setSaving]=useState(false);
  const [saveFailed,setFailed]=useState(false);
  const flush=useCallback(async()=>{
    clearTimeout(timer.current);
    if(saving.current) return saving.current;
    setSaving(true);
    const persist=async()=>{
      while(dirty.current.size){
        const [id,draft]=dirty.current.entries().next().value!;
        const key=cachePrefix.current+id;
        await writer.current(id,draft);
        if(dirty.current.get(id)!==draft) continue;
        dirty.current.delete(id);
        try {if(localStorage.getItem(key)===JSON.stringify(draft)) localStorage.removeItem(key);}
        catch { /* The server acknowledged this revision. */ }
      }
    };
    saving.current=persist().then(()=>setFailed(false)).catch(error=>{
      setFailed(true);
      throw error;
    }).finally(()=>{saving.current=null;setSaving(false);});
    return saving.current;
  },[]);
  const retry=useCallback(()=>{if(dirty.current.size) void flush().catch(()=>toast.error('Draft waiting to sync. Retry before leaving.'));},[flush]);
  const enqueue=useCallback((id:string,draft:Draft)=>{
    dirty.current.set(id,draft);
    try {localStorage.setItem(cachePrefix.current+id,JSON.stringify(draft));}
    catch {toast.warning('This browser cannot keep an offline copy of your draft.');}
    setSaving(true);
    clearTimeout(timer.current);
    timer.current=setTimeout(retry,400);
  },[retry]);
  const beforeSubmit=useCallback(async()=>{
    try {await flush();}
    catch(error){
      if(!(error as Error).message?.includes('Paper deadline passed')) throw error;
      toast.warning('Time expired. Only answers synced before the deadline will count.');
      dirty.current.clear();
    }
  },[flush]);
  useEffect(()=>{
    const protect=(e:BeforeUnloadEvent)=>{if(dirty.current.size)e.preventDefault();};
    window.addEventListener('beforeunload',protect);
    window.addEventListener('online',retry);
    return ()=>{
      window.removeEventListener('beforeunload',protect);
      window.removeEventListener('online',retry);
      clearTimeout(timer.current);
      retry();
    };
  },[retry]);
  return {cachePrefix,dirty,enqueue,flush,beforeSubmit,isSaving,saveFailed};
}
