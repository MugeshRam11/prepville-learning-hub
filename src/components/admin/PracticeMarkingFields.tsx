import {defaults, PracticeModeEditor, type EditorConfig} from './PracticeModeEditor';
import { Input } from '@/components/ui/input';
import { Textarea } from '@/components/ui/textarea';

export interface PracticeAnswerConfig {
  tolerance?: number;
  options?: { id: string; content: string }[];
}
export interface MarkingFields {
  answer_type: string;
  answer_key?:string;
  editor_config?: EditorConfig;
  answer_config?: PracticeAnswerConfig;
  marking_rubric?: string[];
}

export function PracticeMarkingFields({value,change}: {
  value: MarkingFields; change: (fields: Partial<MarkingFields>) => void;
}) {
  return <div className="grid gap-3">
    <label>Marking rubric (one criterion per line)
      <Textarea value={(value.marking_rubric || []).join('\n')}
        onChange={event => change({marking_rubric: event.target.value.split('\n')})} />
    </label>
    {value.answer_type in defaults ?
      <PracticeModeEditor kind={value.answer_type} config={value.editor_config ?? (value.answer_type==='multiple_choice' ? {
        ...defaults.multiple_choice(),options:(value.answer_config?.options ?? []).map((o,i)=>({...o,label:String.fromCharCode(65+i)})),
        correctOptionIds:value.answer_key?[value.answer_key]:[]
      } : undefined)} change={editor_config=>change({editor_config,...('correctOptionIds' in editor_config ?
        {answer_key:editor_config.correctOptionIds.join(', ')} : {})})}/> :
      <label>Numeric tolerance
        <Input type="number" min="0" step="any" value={value.answer_config?.tolerance ?? 0}
          onChange={event => change({answer_config: {tolerance: Number(event.target.value)}})} />
      </label>}
  </div>;
}
