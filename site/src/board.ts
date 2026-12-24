/**
 * Turns the status table into a split-flap departures board that flips to its
 * values when it scrolls into view. The table's text stays for screen readers.
 */
import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(ScrollTrigger);

const DRUM = ' ABCDEFGHIJKLMNOPQRSTUVWXYZ';
const FLIP = 0.055; // seconds per letter

interface Flap {
  glyph: HTMLElement;
  target: string;
  /** Seconds before it starts, and letters it turns through. */
  delay: number;
  turns: number;
  shown: number;
}

export function flapBoard(): void {
  const board = document.querySelector<HTMLElement>('.board')!;
  const flaps: Flap[] = [];
  // A phone has room for one column of flaps; the others stay plain text.
  const phone = matchMedia('(max-width: 760px)').matches;

  board.querySelectorAll('tbody tr').forEach((row, rowIndex) => {
    let column = 0;
    for (const cell of row.querySelectorAll<HTMLTableCellElement>('td')) {
      const text = cell.textContent!.trim();
      if (text === 'Compiling') cell.classList.add('is-compiling');
      if (phone && cell.cellIndex > 0) continue;
      const label = document.createElement('span');
      label.className = 'sr-only';
      label.textContent = text;
      const strip = document.createElement('span');
      strip.className = 'flaps';
      strip.setAttribute('aria-hidden', 'true');

      for (const target of text.toUpperCase().padEnd(Number(cell.dataset.cells))) {
        const flap = document.createElement('span');
        flap.className = 'flap';
        const glyph = document.createElement('span');
        flap.append(glyph);
        strip.append(flap);
        flaps.push({
          glyph,
          target,
          delay: rowIndex * 0.09 + column * 0.018,
          turns: target === ' ' ? 3 : 7 + Math.floor(Math.random() * 9),
          shown: -1,
        });
        column++;
      }
      cell.replaceChildren(label, strip);
    }
  });

  const clock = { time: 0 };
  const end = Math.max(...flaps.map((flap) => flap.delay + flap.turns * FLIP));
  const render = (): void => {
    for (const flap of flaps) {
      if (flap.shown === flap.turns) continue;
      const elapsed = (clock.time - flap.delay) / FLIP;
      if (elapsed < 0) continue;
      const turn = Math.min(Math.floor(elapsed), flap.turns);
      if (turn !== flap.shown) {
        flap.shown = turn;
        const index = DRUM.indexOf(flap.target) - (flap.turns - turn);
        flap.glyph.textContent = DRUM[(index + DRUM.length * 2) % DRUM.length]!;
      }
      flap.glyph.style.transform = turn === flap.turns ? '' : `scaleY(${0.35 + 0.65 * (elapsed % 1)})`;
    }
  };
  gsap.to(clock, {
    time: end + 0.05,
    duration: end + 0.05,
    ease: 'none',
    onUpdate: render,
    scrollTrigger: { trigger: board, start: 'top 75%', once: true },
  });
}
