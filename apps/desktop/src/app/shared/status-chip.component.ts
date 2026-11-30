import { Component, computed, input } from '@angular/core';
import { CHIP_CLASS, ChipTone } from '../core/ui/status';

/** Etiqueta de estado con el mismo aspecto en todo el panel. */
@Component({
  selector: 'app-chip',
  standalone: true,
  template: `<span class="chip" [class]="toneClass()">{{ label() }}</span>`
})
export class StatusChipComponent {
  readonly tone = input<ChipTone>('neutral');
  readonly label = input.required<string>();
  readonly toneClass = computed(() => CHIP_CLASS[this.tone()]);
}
