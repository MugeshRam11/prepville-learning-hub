import { useCallback, type ReactNode } from 'react';
import { toast } from 'sonner';
import ExamLockdown from './ExamLockdown';

export default function ExamSecurity({active,submit,children}:{
  active:boolean;
  submit:()=>void;
  children:ReactNode;
}) {
  const warn=useCallback((type:string,count:number)=>{
    toast.warning('Security violation: '+type+' ('+count+')');
  },[]);
  const finish=useCallback(()=>{
    toast.error('Maximum violations reached. Submitting exam.');
    submit();
  },[submit]);
  return <ExamLockdown enabled={active} onViolation={warn} maxViolations={3} onMaxViolations={finish}>
    {children}
  </ExamLockdown>;
}
