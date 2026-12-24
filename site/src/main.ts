/**
 * Runway's site entry (index.html). The page is static HTML that reads fine
 * without this script; here it gets its styles, its theme and its motion.
 *
 * Three.js and p5 are large, so each loads on its own: the runway right after
 * first paint, the routes sketch when it is about to scroll into view.
 */
import './styles/site.css';

import { flapBoard } from './board';
import { copyButtons } from './copy';
import { compareSlider, takeOff } from './hero';
import { focusImports } from './imports';
import { DARK_SCHEME_QUERY, followTheme, themeStorage } from './theme';

followTheme({ document, storage: themeStorage(window), darkScheme: matchMedia(DARK_SCHEME_QUERY) });

const motion = document.documentElement.classList.contains('motion');

copyButtons();
const compare = compareSlider();
const flight = motion ? takeOff(compare) : null;
if (motion) {
  focusImports();
  flapBoard();
}

void import('./runway')
  .then(({ mountRunway }) => mountRunway(motion, () => flight?.progress() ?? 0))
  .catch(() => {
    /* No WebGL: the SVG poster stays. */
  });

const routes = document.querySelector<HTMLElement>('.routes__canvas');
if (routes) {
  const near = new IntersectionObserver(
    (entries) => {
      if (!entries.some((entry) => entry.isIntersecting)) return;
      near.disconnect();
      void import('./routes').then(({ mountRoutes }) => mountRoutes(routes, motion));
    },
    { rootMargin: '800px' },
  );
  near.observe(routes);
}
