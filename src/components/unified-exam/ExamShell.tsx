import {useRef,useState,type ReactNode,type RefObject} from 'react';
import type {UnifiedExamData,UnifiedAnswer} from '@/types/answerBlock';
import ExamSecurity from './ExamSecurity';
import UnifiedExamHeader from './UnifiedExamHeader';
import QuestionNavigator from './QuestionNavigator';
import ExamSourcePanel from './ExamSourcePanel';
import ExamQuestionCardsPanel from './ExamQuestionCardsPanel';
import {useExamMode} from '@/contexts/ExamModeContext';

interface Props {
  exam:UnifiedExamData;
  answers:UnifiedAnswer[];
  activeId:string|null;
  activePart:string|null;
  flags:Set<string>;
  navigate:(id:string,part?:string)=>void;
  flag:(id:string,part?:string)=>void;
  change:(id:string,value:unknown,part?:string)=>void;
  submit:()=>Promise<void>;
  scrollRef?:RefObject<HTMLDivElement>;
  saving?:boolean; failed?:boolean;
  connected?:boolean;
  deadline?:string|null;
  overlay?:ReactNode;
}

export default function ExamShell({exam,answers,activeId,activePart,flags,navigate,flag,change,submit,scrollRef,connected,deadline,overlay,saving,failed}:Props) {
  const localRef=useRef<HTMLDivElement>(null);
  const panel=scrollRef ?? localRef;
  const {focusMode}=useExamMode();
  const [busy,setBusy]=useState(false);
  const submitting=useRef(false);
  const active=exam.questions.find(q=>q.id===activeId) ?? exam.questions[0];
  const filled=answers.filter(a=>typeof a.content==='string'?a.content.trim():a.content && Object.keys(a.content).length);
  async function finish(){
    if(submitting.current) return;
    submitting.current=true;
    setBusy(true);
    try { await submit(); } finally { submitting.current=false; setBusy(false); }
  }
  return <ExamSecurity active submit={finish}>
    <div className="h-dvh flex flex-col exam-grid-bg overflow-hidden" aria-busy={busy}>
      {overlay}
      <UnifiedExamHeader title={exam.title} subject={exam.subject} duration={exam.duration} deadline={deadline}
        totalMarks={exam.totalMarks} totalQuestions={exam.questions.length}
        answeredCount={new Set(filled.map(a=>a.questionId)).size}
        totalParts={exam.questions.reduce((n,q)=>n+(q.subQuestions?.length || 1),0)}
        answeredParts={filled.length} onSubmit={finish} isConnected={connected}/>
      <div role="status" className="px-4 text-xs">{failed?'Draft waiting to sync':saving?'Saving…':'No unsaved edits'}</div>
      <nav className="lg:hidden flex gap-2 p-2">
        <select aria-label="Go to question" className="min-w-0 flex-1 border rounded" value={active.id} onChange={e=>navigate(e.target.value)}>
          {exam.questions.map(q=><option key={q.id} value={q.id}>Question {q.questionNumber} {flags.has(q.id)?'⚑':''}</option>)}
        </select>
        <button className="p-2" aria-pressed={flags.has(active.id)} onClick={()=>flag(active.id)}>Flag</button>
      </nav>
      <div className={'flex-1 min-h-0 grid grid-cols-1 grid-rows-[auto_minmax(0,1fr)] lg:grid-rows-1 overflow-hidden '+(focusMode.isActive?'lg:grid-cols-2':'lg:grid-cols-[auto_minmax(0,2fr)_minmax(0,2.4fr)]')}>
        {!focusMode.isActive && <QuestionNavigator examData={exam} answers={answers} activeQuestionId={active.id}
          activeSubQuestionId={activePart} onNavigate={navigate} flaggedQuestions={flags} onToggleFlag={flag} scrollContainerRef={panel}/>}
        <ExamSourcePanel question={active} className="max-h-[28dvh] lg:max-h-none border-r min-h-0"/>
        <ExamQuestionCardsPanel key={active.id} question={active} answers={answers} onAnswerChange={change}
          activeSubQuestionId={activePart} scrollRef={panel} className="min-w-0 min-h-0"/>
      </div>
    </div>
  </ExamSecurity>;
}
