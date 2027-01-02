import type { Bench } from './bench';
import { clamp, find } from './find';

const ACROSS = 25;
const DOWN = 17;
const CELL = 40;

/** Enlarges the edge of the visitor's own frame. Scrolling moves it along the top edge. */
export function startLoupe(bench: Bench): void {
  const canvas = find('#loupe', HTMLCanvasElement);
  const section = canvas.closest('section');
  const reading = find('#reading', HTMLOutputElement);
  const swatch = find('#swatch', HTMLElement);
  const context = canvas.getContext('2d');
  const source = document.createElement('canvas');
  const sourceContext = source.getContext('2d', { willReadFrequently: true });
  if (!context || !sourceContext || !section) return;
  canvas.width = ACROSS * CELL;
  canvas.height = DOWN * CELL;
  let queued = false;

  const draw = (): void => {
    queued = false;
    if (source.width < ACROSS) return;
    const box = section.getBoundingClientRect();
    if (box.bottom < 0 || box.top > innerHeight) return;
    const progress = clamp((innerHeight - box.top) / (innerHeight + box.height), 0, 1);
    const { x, y, w, h } = bench.crop();
    const middleX = Math.round(clamp(x + w * progress, ACROSS, source.width - ACROSS));
    const middleY = Math.round(clamp(y + h * 0.12, DOWN, source.height - DOWN));
    const { data } = sourceContext.getImageData(middleX - (ACROSS - 1) / 2, middleY - (DOWN - 1) / 2, ACROSS, DOWN);
    context.clearRect(0, 0, canvas.width, canvas.height);
    for (let index = 0; index < ACROSS * DOWN; index += 1) {
      const at = index * 4;
      context.fillStyle = `rgb(${data[at] ?? 0} ${data[at + 1] ?? 0} ${data[at + 2] ?? 0})`;
      context.fillRect((index % ACROSS) * CELL, Math.floor(index / ACROSS) * CELL, CELL, CELL);
    }
    const center = ((DOWN - 1) / 2) * ACROSS + (ACROSS - 1) / 2;
    context.strokeStyle = '#ffffff';
    context.lineWidth = 5;
    context.strokeRect(((ACROSS - 1) / 2) * CELL, ((DOWN - 1) / 2) * CELL, CELL, CELL);
    const hex = `#${[0, 1, 2].map(part => (data[center * 4 + part] ?? 0).toString(16).padStart(2, '0')).join('')}`;
    swatch.style.setProperty('--swatch', hex);
    reading.textContent = `${hex} at ${middleX}, ${middleY}`;
  };
  const queue = (): void => { if (!queued) { queued = true; requestAnimationFrame(draw); } };
  const load = (): void => {
    source.width = bench.image.naturalWidth;
    source.height = bench.image.naturalHeight;
    sourceContext.drawImage(bench.image, 0, 0);
    queue();
  };
  if (bench.image.complete && bench.image.naturalWidth > 0) load(); else bench.image.addEventListener('load', load, { once: true });
  bench.onChange(queue);
  addEventListener('scroll', queue, { passive: true });
  addEventListener('resize', queue);
}
