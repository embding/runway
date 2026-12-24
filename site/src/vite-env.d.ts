/// <reference types="vite/client" />

// p5 ships no types for its parts.
declare module 'p5/core' {
  const p5: unknown;
  export default p5;
}
declare module 'p5/color' {
  const addon: (p5: unknown) => void;
  export default addon;
}
declare module 'p5/math' {
  const addon: (p5: unknown) => void;
  export default addon;
}
declare module 'p5/utilities' {
  const addon: (p5: unknown) => void;
  export default addon;
}
