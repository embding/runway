/**
 * "How it works" as one drawing (p5). Each thread is a line of your source:
 * tangled as it is read, combed parallel by the rewrite, bound together at the
 * link, then drawn out to each platform. The stages sit above the four steps.
 */
import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

import p5, { type Sketch } from './p5';

gsap.registerPlugin(ScrollTrigger);

/** Heights the routes land at; the labels in site.css use the same ones. */
const ENDS = [0.16, 0.5, 0.84];
const STEP = 1 / 72;

const ease = (from: number, to: number, x: number): number => {
  const t = Math.min(Math.max((x - from) / (to - from), 0), 1);
  return t * t * t * (t * (t * 6 - 15) + 10);
};

export function mountRoutes(host: HTMLElement, motion: boolean): void {
  const drawn = { value: motion ? 0 : 1 };

  new p5((p: Sketch) => {
    let ink = '#16181b';
    let red = '#d01c33';
    let labels = 110;
    let visible = !motion;
    const count = host.clientWidth < 700 ? 42 : 84;

    const measure = (): void => {
      const style = getComputedStyle(document.documentElement);
      ink = style.getPropertyValue('--ink').trim();
      red = style.getPropertyValue('--red').trim();
      const widths = [...document.querySelectorAll<HTMLElement>('.routes__ends li')].map((li) => li.offsetWidth);
      labels = Math.max(...widths) + 18;
    };

    /** Height (0–1) of thread `i` at `x` (0–1). */
    const thread = (i: number, x: number, time: number): number => {
      const lane = (i + 0.5) / count;
      const tangle = (p.noise(i * 0.37, x * 5.2, time) - 0.5) * 1.25 + (p.noise(i * 1.9 + 40, x * 2.1, time) - 0.5) * 0.7;
      const combed = 0.2 + lane * 0.6;
      const bound = 0.5 + (lane - 0.5) * 0.07;
      const end = ENDS[i % 3]! + (lane - 0.5) * 0.05;

      const read = combed + tangle * (1 - ease(0.1, 0.36, x));
      const linked = p.lerp(read, bound, ease(0.42, 0.62, x));
      return p.lerp(linked, end, ease(0.7, 0.97, x));
    };

    p.setup = () => {
      measure();
      p.createCanvas(host.clientWidth, host.clientHeight);
      p.noiseSeed(8);
      p.noiseDetail(2, 0.5);
      if (!motion) p.noLoop();
    };

    p.draw = () => {
      if (motion && !visible) return;
      p.clear();
      const ctx = p.drawingContext as CanvasRenderingContext2D;
      const time = motion ? p.millis() * 0.00007 : 0;
      const width = p.width - labels;
      const { height } = p;
      const reach = drawn.value;
      ctx.lineWidth = 1;
      ctx.lineJoin = 'round';

      for (let i = 0; i < count; i++) {
        const lead = i % 14 === 5;
        ctx.strokeStyle = lead ? red : ink;
        ctx.globalAlpha = lead ? 1 : 0.26;
        ctx.beginPath();
        for (let x = 0; x <= reach + 1e-6; x += STEP) {
          ctx.lineTo(x * width, thread(i, x, time) * height);
        }
        ctx.stroke();

        // A signal runs down each red thread.
        if (lead && motion) {
          const x = (p.millis() * 0.00011 + i * 0.137) % 1;
          if (x < reach) {
            ctx.fillStyle = red;
            ctx.beginPath();
            ctx.arc(x * width, thread(i, x, time) * height, 3, 0, Math.PI * 2);
            ctx.fill();
          }
        }
      }
      ctx.globalAlpha = 1;
    };

    const refresh = (): void => {
      measure();
      if (!motion) p.redraw();
    };
    new ResizeObserver(() => {
      if (p.width === host.clientWidth && p.height === host.clientHeight) return;
      measure();
      p.resizeCanvas(host.clientWidth, host.clientHeight);
    }).observe(host);
    new MutationObserver(refresh).observe(document.documentElement, { attributeFilter: ['data-theme'] });
    new IntersectionObserver(([entry]) => {
      visible = !motion || Boolean(entry?.isIntersecting);
    }).observe(host);
  }, host);

  if (motion) {
    gsap.to(drawn, {
      value: 1,
      ease: 'none',
      scrollTrigger: { trigger: host, start: 'top 85%', end: 'center 50%', scrub: 0.5 },
    });
    gsap.from('.routes__ends li', {
      opacity: 0,
      x: -10,
      stagger: 0.12,
      duration: 0.6,
      scrollTrigger: { trigger: host, start: 'center 56%', toggleActions: 'play none none reverse' },
    });
  }
}
