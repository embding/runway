/**
 * The hero's DOM half: the Linux / Windows comparison, and the scroll that
 * lifts its window off the runway. The runway itself is runway.ts.
 */
import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(ScrollTrigger);

export interface Compare {
  /** Moves the divider (0–100), until the reader has moved it themselves. */
  suggest(split: number): void;
}

export function compareSlider(): Compare {
  const root = document.querySelector<HTMLElement>('.compare')!;
  const range = root.querySelector<HTMLInputElement>('.compare__range')!;
  let touched = false;
  const show = (split: number): void => {
    root.style.setProperty('--split', `${split}%`);
    range.setAttribute('aria-valuetext', `${Math.round(split)}% Linux, ${Math.round(100 - split)}% Windows`);
  };
  range.addEventListener('input', () => {
    touched = true;
    show(range.valueAsNumber);
  });
  show(range.valueAsNumber);
  return {
    suggest(split) {
      if (touched) return;
      range.value = String(split);
      show(split);
    },
  };
}

/** @returns the flight's progress: 0 on the runway, 1 with the window landed. */
export function takeOff(compare: Compare): { progress(): number } {
  const stage = document.querySelector<HTMLElement>('.hero__stage')!;
  const flight = stage.querySelector<HTMLElement>('.flight')!;
  const frame = flight.querySelector<HTMLElement>('.compare')!;
  const range = flight.querySelector<HTMLInputElement>('.compare__range')!;

  // Parked: flat on the tarmac, its far edge toward the horizon. Measured, so
  // the window sits the same way at every screen size.
  const narrow = (): boolean => stage.clientWidth < stage.clientHeight;
  const parked: gsap.TweenVars = {
    transformOrigin: () => `50% ${frame.offsetHeight / 2}px`,
    y: () => stage.clientHeight * (narrow() ? 0.92 : 0.91) - flight.offsetTop - frame.offsetHeight / 2,
    z: () => stage.clientHeight * (narrow() ? -0.35 : -0.42),
    rotationX: 74,
    scale: () => (narrow() ? 0.72 : 0.5),
  };

  const split = { value: 100 };
  const timeline = gsap.timeline({
    defaults: { ease: 'none' },
    scrollTrigger: {
      trigger: '.hero',
      start: 'top top',
      end: 'bottom bottom',
      scrub: 0.6,
      invalidateOnRefresh: true,
    },
  });
  timeline
    .to('.hero__copy', { yPercent: -28, autoAlpha: 0, duration: 0.26, ease: 'power1.in' }, 0)
    .fromTo(flight, parked, { y: 0, z: 0, rotationX: 0, scale: 1, duration: 0.6, ease: 'power1.inOut' }, 0)
    .fromTo('.flight__caption', { autoAlpha: 0 }, { autoAlpha: 1, duration: 0.1 }, 0.58)
    .fromTo('.compare__line', { autoAlpha: 0 }, { autoAlpha: 1, duration: 0.04 }, 0.58)
    .to(
      split,
      { value: 50, duration: 0.24, ease: 'power2.inOut', onUpdate: () => compare.suggest(split.value) },
      0.6,
    )
    // Only a window that has landed can be dragged.
    .set(range, { pointerEvents: 'auto' }, 0.6)
    .to({}, { duration: 0.12 });
  gsap.set(range, { pointerEvents: 'none' });
  compare.suggest(100);

  // Arrival, once: the headline rises and the window taxis into place.
  if (scrollY < innerHeight / 2) {
    gsap.from('.hero__title .line > span', { yPercent: 105, duration: 1.1, ease: 'expo.out', stagger: 0.09 });
    gsap.from('.hero__lede, .hero__actions', { opacity: 0, y: 14, duration: 0.9, ease: 'power2.out', stagger: 0.1, delay: 0.35 });
    gsap.from(frame, { opacity: 0, y: -flight.offsetHeight * 0.9, duration: 1.6, ease: 'expo.out', delay: 0.15 });
  }

  return { progress: () => timeline.progress() };
}
