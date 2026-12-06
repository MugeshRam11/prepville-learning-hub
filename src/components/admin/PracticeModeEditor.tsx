import MultipleChoiceConfigEditor,{createDefaultMCQConfig} from '@/components/answer-types/multiple-choice/MultipleChoiceConfigEditor';
import GraphPlotConfigEditor, {createDefaultGraphPlotConfig} from '@/components/answer-types/graph-plot/GraphPlotConfigEditor';
import DragDropMatchingEditor, {createDefaultDragDropConfig} from '@/components/answer-types/drag-drop/DragDropMatchingEditor';
import ArrangeOrderEditor, {createDefaultArrangeOrderConfig} from '@/components/answer-types/arrange-order/ArrangeOrderEditor';
import ImageDropZoneEditor, {createDefaultImageDropConfig} from '@/components/answer-types/image-drop/ImageDropZoneEditor';
import ImageFillBlanksEditor, {createDefaultImageFillBlanksConfig} from '@/components/answer-types/image-fill-blanks/ImageFillBlanksEditor';
import VennDiagramEditor, {createDefaultVennConfig} from '@/components/answer-types/venn-diagram/VennDiagramEditor';
import { ANSWER_BLOCK_OPTIONS } from './AnswerBlockTypeSelector';

export const defaults = {
  multiple_choice:createDefaultMCQConfig,
  graph_plot: createDefaultGraphPlotConfig,
  drag_drop: createDefaultDragDropConfig,
  arrange_order: createDefaultArrangeOrderConfig,
  image_drop: createDefaultImageDropConfig,
  image_fill_blanks: createDefaultImageFillBlanksConfig,
  venn_drag: createDefaultVennConfig,
};
export type EditorConfig = ReturnType<(typeof defaults)[keyof typeof defaults]>;
export const practiceModes = [
  ...ANSWER_BLOCK_OPTIONS.filter(o=>o.value in defaults || ['text_equation','multiple_choice'].includes(o.value)),
  {value:'short_answer',label:'Short answer'},
  {value:'working_box',label:'Extended working box'}
];

export function initialConfig(kind:string): EditorConfig | undefined {
  return Object.prototype.hasOwnProperty.call(defaults,kind) ? defaults[kind as keyof typeof defaults]() : undefined;
}

export function PracticeModeEditor({kind,config,change}:{kind:string;config?:EditorConfig;change:(value:EditorConfig)=>void}) {
  switch(kind) {
    case 'multiple_choice': return <MultipleChoiceConfigEditor config={config as ReturnType<typeof createDefaultMCQConfig> ?? createDefaultMCQConfig()} onChange={change}/>;
    case 'graph_plot': return <GraphPlotConfigEditor config={{...defaults.graph_plot(),...config as ReturnType<typeof defaults.graph_plot>}} onChange={change}/>;
    case 'drag_drop': return <DragDropMatchingEditor config={{...defaults.drag_drop(),...config as ReturnType<typeof defaults.drag_drop>}} onChange={change}/>;
    case 'arrange_order': return <ArrangeOrderEditor config={{...defaults.arrange_order(),...config as ReturnType<typeof defaults.arrange_order>}} onChange={change}/>;
    case 'image_drop': return <ImageDropZoneEditor config={{...defaults.image_drop(),...config as ReturnType<typeof defaults.image_drop>}} onChange={change}/>;
    case 'image_fill_blanks': return <ImageFillBlanksEditor config={{...defaults.image_fill_blanks(),...config as ReturnType<typeof defaults.image_fill_blanks>}} onChange={change}/>;
    case 'venn_drag': return <VennDiagramEditor config={{...defaults.venn_drag(),...config as ReturnType<typeof defaults.venn_drag>}} onChange={change}/>;
    default: return null;
  }
}
