/** Lights the framework that is level with the sticky `import`. */
import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(ScrollTrigger);

export function focusImports(): void {
  const keyword = document.querySelector<HTMLElement>('.imports__keyword')!;
  const names = [...document.querySelectorAll<HTMLElement>('.imports__list li')];

  const update = (): void => {
    const level = keyword.getBoundingClientRect().top;
    const tops = names.map((name) => name.getBoundingClientRect().top);
    names.forEach((name, i) => {
      const rows = Math.abs(tops[i]! - level) / name.offsetHeight;
      name.style.opacity = String(gsap.utils.clamp(0.16, 1, 1.12 - rows * 0.62));
    });
  };
  ScrollTrigger.create({ trigger: '.imports', start: 'top bottom', end: 'bottom top', onUpdate: update, onRefresh: update });
}
