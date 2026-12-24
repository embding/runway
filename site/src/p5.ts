/**
 * p5 with only the parts the sketch uses. The full build is over twice the
 * size.
 */
import type P5 from 'p5';
import core from 'p5/core';
import color from 'p5/color';
import math from 'p5/math';
import utilities from 'p5/utilities';

for (const addon of [color, math, utilities]) addon(core);

export default core as typeof P5;
export type Sketch = P5;
