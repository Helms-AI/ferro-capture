import { clamp, find } from './find';

const WIDTH = 384;
const HEIGHT = 256;
/** Difference, from 0 to 255, that counts as a change. Below it is compression noise. */
const NOISE = 26;

function pixels(image: HTMLImageElement): Uint8ClampedArray | null {
  const canvas = document.createElement('canvas');
  canvas.width = WIDTH;
  canvas.height = HEIGHT;
  const context = canvas.getContext('2d');
  context?.drawImage(image, 0, 0, WIDTH, HEIGHT);
  return context?.getImageData(0, 0, WIDTH, HEIGHT).data ?? null;
}

export function startCompare(): void {
  const pair = find('#pair', HTMLElement);
  const before = find('#pair img:first-child', HTMLImageElement);
  const after = find('#pair .after', HTMLImageElement);
  const heat = find('#heat', HTMLCanvasElement);
  const split = find('#split', HTMLInputElement);
  const changed = find('#changed', HTMLOutputElement);

  const place = (percent: number): void => {
    split.value = String(percent);
    pair.style.setProperty('--split', `${percent}%`);
  };
  split.addEventListener('input', () => place(Number(split.value)));
  const follow = (event: PointerEvent): void => {
    const box = pair.getBoundingClientRect();
    place(clamp(((event.clientX - box.left) / box.width) * 100, 0, 100));
  };
  pair.addEventListener('pointerdown', event => { if (pair.dataset['view'] !== 'heat') { pair.setPointerCapture(event.pointerId); follow(event); } });
  pair.addEventListener('pointermove', event => { if (pair.hasPointerCapture(event.pointerId)) follow(event); });
  for (const choice of document.querySelectorAll<HTMLInputElement>('input[name="view"]')) {
    choice.addEventListener('change', () => {
      pair.dataset['view'] = choice.value;
      split.disabled = choice.value === 'heat';
    });
  }

  const measure = async (): Promise<void> => {
    await Promise.all([before.decode(), after.decode()]);
    const a = pixels(before);
    const b = pixels(after);
    heat.width = WIDTH;
    heat.height = HEIGHT;
    const context = heat.getContext('2d');
    if (!a || !b || !context) return;
    const picture = context.createImageData(WIDTH, HEIGHT);
    let count = 0;
    for (let at = 0; at < a.length; at += 4) {
      const difference = Math.max(...[0, 1, 2].map(part => Math.abs((a[at + part] ?? 0) - (b[at + part] ?? 0))));
      const isChanged = difference > NOISE;
      if (isChanged) count += 1;
      picture.data.set(isChanged ? [220, 38, 38, clamp(90 + difference * 2, 0, 255)] : [0, 0, 0, 0], at);
    }
    context.putImageData(picture, 0, 0);
    changed.textContent = `${((count / (WIDTH * HEIGHT)) * 100).toFixed(1)}% of the picture changed`;
  };
  new IntersectionObserver((entries, observer) => {
    if (!entries.some(entry => entry.isIntersecting)) return;
    observer.disconnect();
    void measure().catch(() => { changed.textContent = 'The pictures could not be compared'; });
  }, { rootMargin: '400px' }).observe(pair);
  place(50);
}
