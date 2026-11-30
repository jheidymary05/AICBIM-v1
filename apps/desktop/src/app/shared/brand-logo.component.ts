import { Component, Input } from '@angular/core';

@Component({
  selector: 'app-brand-logo',
  standalone: true,
  template: `
    <span class="brand-float">
      <span
        class="brand-tilt"
        (pointermove)="onMove($event)"
        (pointerleave)="reset($event)">

        <img
          [src]="src"
          alt="AIC BIM"
          [class]="imgClass"
          width="1016"
          height="938" />
      </span>
    </span>
  `,
  styles: [`
    :host {
      display: inline-block;
      perspective: 720px;
    }

    .brand-float {
      display: inline-block;
      animation: brand-float 5.5s ease-in-out infinite;
    }

    .brand-tilt {
      display: inline-block;
      transform-style: preserve-3d;
      transform:
        rotateX(var(--rx, 0deg))
        rotateY(var(--ry, 0deg))
        translate3d(var(--tx, 0px), var(--ty, 0px), 0)
        scale(var(--scale, 1));
      transition: transform 0.18s ease-out, filter 0.25s ease;
      will-change: transform;
    }

    .brand-tilt:hover {
      --scale: 1.06;
      filter:
        drop-shadow(0 12px 22px rgba(0, 0, 0, 0.22))
        drop-shadow(0 0 16px rgba(27, 157, 169, 0.45));
    }

    img {
      display: block;
      transform: translateZ(12px);
    }

    @keyframes brand-float {
      0%, 100% { transform: translateY(0); }
      50% { transform: translateY(-5px); }
    }

    @media (prefers-reduced-motion: reduce) {
      .brand-float { animation: none; }
      .brand-tilt { transition: none; }
    }
  `]
})
export class BrandLogoComponent {
  @Input() variant: 'color' | 'light' = 'color';
  @Input() imgClass = 'h-24 w-auto';

  get src(): string {
    return this.variant === 'light'
      ? 'assets/logo-aicbim-light.png'
      : 'assets/logo-aicbim-hd.png';
  }

  onMove(event: PointerEvent): void {
    if (event.pointerType === 'touch') return;

    const el = event.currentTarget as HTMLElement;
    const rect = el.getBoundingClientRect();
    const x = (event.clientX - rect.left) / rect.width - 0.5;
    const y = (event.clientY - rect.top) / rect.height - 0.5;

    el.style.setProperty('--rx', `${(-y * 16).toFixed(2)}deg`);
    el.style.setProperty('--ry', `${(x * 20).toFixed(2)}deg`);
    el.style.setProperty('--tx', `${(x * 12).toFixed(2)}px`);
    el.style.setProperty('--ty', `${(y * 10).toFixed(2)}px`);
  }

  reset(event: PointerEvent): void {
    const el = event.currentTarget as HTMLElement;
    el.style.setProperty('--rx', '0deg');
    el.style.setProperty('--ry', '0deg');
    el.style.setProperty('--tx', '0px');
    el.style.setProperty('--ty', '0px');
  }
}
