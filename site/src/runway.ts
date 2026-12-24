/**
 * The runway behind the headline: Runway's mark, laid flat to the horizon.
 *
 * One plane whose fragment shader paints the brand gradient and cuts the
 * centre-line dashes through it, plus a row of lights down each edge. The
 * camera never tilts: its lens is shifted so the horizon stays at --horizon,
 * which is also the CSS perspective origin of the window parked on it.
 * Scrolling climbs, so the runway narrows to a thread as the ground drops away.
 */
import gsap from 'gsap';
import {
  BufferAttribute,
  BufferGeometry,
  Color,
  Mesh,
  PerspectiveCamera,
  PlaneGeometry,
  Points,
  Scene,
  ShaderMaterial,
  Vector3,
  WebGLRenderer,
} from 'three';

const LENGTH = 420;
/** The surface starts just ahead of the lens: a corner on the camera plane has no depth to interpolate. */
const START = 1;
const HALF_WIDTH = 1.62;
const LIGHTS = 56;
const LIGHT_GAP = 3.2;
const GROUND = 1.5;
const CEILING = 11;

/** sRGB components, written straight to the canvas (no colour management). */
const rgb = (hex: string): Vector3 => {
  const c = new Color().setStyle(hex, '');
  return new Vector3(c.r, c.g, c.b);
};

export function mountRunway(motion: boolean, progress: () => number): void {
  const canvas = document.querySelector<HTMLCanvasElement>('.hero__canvas')!;
  const renderer = new WebGLRenderer({ canvas, alpha: true, antialias: true, powerPreference: 'low-power' });
  const scene = new Scene();
  const camera = new PerspectiveCamera(45, 1, 0.1, LENGTH);

  const shared = {
    uTravel: { value: 0 },
    uReach: { value: motion ? 0 : 1 },
    uFade: { value: 1 },
  };

  const surface = new ShaderMaterial({
    transparent: true,
    depthWrite: false,
    uniforms: { ...shared, uNear: { value: rgb('#ed213a') }, uFar: { value: rgb('#93291e') } },
    vertexShader: /* glsl */ `
      varying vec3 vWorld;
      void main() {
        vWorld = (modelMatrix * vec4(position, 1.0)).xyz;
        gl_Position = projectionMatrix * viewMatrix * vec4(vWorld, 1.0);
      }`,
    fragmentShader: /* glsl */ `
      uniform float uTravel, uReach, uFade;
      uniform vec3 uNear, uFar;
      varying vec3 vWorld;

      float box(vec2 p, vec2 half_, float r) {
        vec2 q = abs(p) - half_ + r;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
      }

      void main() {
        float d = -vWorld.z;
        const float period = 5.2;
        float along = mod(d + uTravel, period) - period * 0.5;
        float dash = box(vec2(vWorld.x, along), vec2(0.105, 1.35), 0.1);
        // Coverage per axis: far dashes are much thinner than a pixel is deep.
        float soft = max(length(vec2(dFdx(dash), dFdy(dash))), 1e-4);
        float cut = 1.0 - smoothstep(-soft, soft, dash);
        cut *= 1.0 - smoothstep(34.0, 70.0, d);

        vec3 color = mix(uNear, uFar, smoothstep(2.5, 26.0, d));
        float haze = exp(-pow(d / 58.0, 1.4));
        float reach = 1.0 - smoothstep(uReach * 150.0 - 30.0, uReach * 150.0, d);
        gl_FragColor = vec4(color, (1.0 - cut) * haze * reach * uFade);
      }`,
  });
  const plane = new Mesh(new PlaneGeometry(HALF_WIDTH * 2, LENGTH, 1, 60), surface);
  plane.rotation.x = -Math.PI / 2;
  plane.position.z = -LENGTH / 2 - START;
  scene.add(plane);

  const lamps = new ShaderMaterial({
    transparent: true,
    depthWrite: false,
    uniforms: { ...shared, uColor: { value: rgb('#16181b') }, uGlow: { value: 0 }, uSize: { value: 1 } },
    vertexShader: /* glsl */ `
      uniform float uTravel, uSize, uGlow, uReach;
      varying float vAlpha;
      void main() {
        vec3 p = position;
        float span = ${(LIGHTS * LIGHT_GAP).toFixed(1)};
        p.z = -mod(-position.z - uTravel, span);
        gl_Position = projectionMatrix * viewMatrix * vec4(p, 1.0);
        float d = -p.z;
        gl_PointSize = clamp(uSize * mix(1.0, 5.0, uGlow) / gl_Position.w, 1.5, 90.0);
        vAlpha = exp(-pow(d / 62.0, 1.4)) * (1.0 - smoothstep(uReach * 150.0 - 30.0, uReach * 150.0, d));
      }`,
    fragmentShader: /* glsl */ `
      uniform vec3 uColor;
      uniform float uGlow, uFade;
      varying float vAlpha;
      void main() {
        float r = length(gl_PointCoord - 0.5) * 2.0;
        float dot_ = 1.0 - smoothstep(0.7, 1.0, r);
        float lamp = 1.0 - smoothstep(0.12, 0.24, r);
        float halo = pow(max(1.0 - r, 0.0), 3.0) * 0.45;
        gl_FragColor = vec4(uColor, mix(dot_ * 0.55, max(lamp, halo), uGlow) * vAlpha * uFade);
      }`,
  });
  const positions = new Float32Array(LIGHTS * 2 * 3);
  for (let i = 0; i < LIGHTS * 2; i++) {
    positions.set([(i % 2 ? 1 : -1) * (HALF_WIDTH + 0.34), 0, -Math.floor(i / 2) * LIGHT_GAP], i * 3);
  }
  const points = new Points(new BufferGeometry().setAttribute('position', new BufferAttribute(positions, 3)), lamps);
  points.frustumCulled = false;
  scene.add(points);

  const pointer = { x: 0 };
  let lastProgress = progress();

  const draw = (): void => {
    const p = progress();
    const climb = gsap.parseEase('power2.in')(Math.min(p / 0.62, 1));
    camera.position.set(pointer.x, GROUND + (CEILING - GROUND) * climb, 0);
    // Gone by the time the stage lets go, so its lower edge never shows.
    shared.uFade.value = (1 - 0.88 * climb) * (1 - gsap.utils.clamp(0, 1, (p - 0.7) / 0.25));
    renderer.render(scene, camera);
  };

  const paint = (): void => {
    const dark = document.documentElement.dataset.theme === 'dark';
    lamps.uniforms.uColor!.value = rgb(dark ? '#ffe9d2' : '#16181b');
    lamps.uniforms.uGlow!.value = dark ? 1 : 0;
    draw();
  };

  const resize = (): void => {
    const { clientWidth: width, clientHeight: height } = canvas;
    if (!width || !height) return;
    const horizon = parseFloat(getComputedStyle(canvas).getPropertyValue('--horizon')) / 100;
    const ratio = Math.min(devicePixelRatio, 2);
    renderer.setPixelRatio(ratio);
    renderer.setSize(width, height, false);
    camera.aspect = width / height;
    // Shift the lens, not the camera: lines keep converging on the horizon.
    camera.setViewOffset(width, height, 0, (0.5 - horizon) * height, width, height);
    lamps.uniforms.uSize!.value = height * ratio * 0.045;
    draw();
  };

  new ResizeObserver(resize).observe(canvas);
  new MutationObserver(paint).observe(document.documentElement, { attributeFilter: ['data-theme'] });
  resize();
  paint();
  document.documentElement.classList.add('scene-ready');
  if (!motion) return;

  gsap.to(shared.uReach, { value: 1.6, duration: 2.2, ease: 'power2.out' });

  if (matchMedia('(hover: hover)').matches) {
    const sway = gsap.quickTo(pointer, 'x', { duration: 1.4, ease: 'power3.out' });
    addEventListener('pointermove', (event) => sway((event.clientX / innerWidth - 0.5) * 0.36), { passive: true });
  }

  const tick = (_time: number, delta: number): void => {
    const p = progress();
    shared.uTravel.value += Math.min(delta, 64) * 0.0014 + (p - lastProgress) * 90;
    lastProgress = p;
    draw();
  };
  new IntersectionObserver(([entry]) => {
    if (entry?.isIntersecting) gsap.ticker.add(tick);
    else gsap.ticker.remove(tick);
  }).observe(canvas);
}
