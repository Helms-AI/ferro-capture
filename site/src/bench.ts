import { clamp, find } from './find';

/** Part of the photograph, in its own pixels. */
export interface Crop { x: number; y: number; w: number; h: number }

export interface Bench {
  readonly image: HTMLImageElement;
  readonly crop: () => Crop;
  readonly onChange: (listener: () => void) => void;
}

const SMALLEST = 48;

export function startBench(moved: () => void): Bench {
  const bench = find('#bench', HTMLDivElement);
  const image = find('#bench img', HTMLImageElement);
  const pick = find('#pick', HTMLDivElement);
  const tag = find('#tag', HTMLDivElement);
  const measure = find('#measure', HTMLOutputElement);
  const hint = find('#hint', HTMLParagraphElement);
  const save = find('#save', HTMLButtonElement);
  const listeners: (() => void)[] = [];
  const photo = { width: 1536, height: 1024 };
  // The opening frame fits the head of the capturer, whose corners are the same shape.
  let crop: Crop = { x: 440, y: 248, w: 268, h: 272 };

  /** Scale and offset of the photograph, which fills its area and is cut at the edges. */
  const fit = (): { scale: number; left: number; top: number } => {
    const scale = Math.max(bench.clientWidth / photo.width, bench.clientHeight / photo.height);
    return { scale, left: (bench.clientWidth - photo.width * scale) / 2, top: (bench.clientHeight - photo.height * scale) / 2 };
  };
  const draw = (): void => {
    const { scale, left, top } = fit();
    const box = { x: crop.x * scale + left, y: crop.y * scale + top, w: crop.w * scale, h: crop.h * scale };
    pick.style.transform = `translate(${box.x}px, ${box.y}px)`;
    pick.style.width = `${box.w}px`;
    pick.style.height = `${box.h}px`;
    measure.textContent = `${Math.round(crop.w)} × ${Math.round(crop.h)}`;
    const below = box.y + box.h + 12 + tag.offsetHeight < bench.clientHeight;
    tag.style.transform = `translate(${clamp(box.x, 12, bench.clientWidth - tag.offsetWidth - 12)}px, ${below ? box.y + box.h + 12 : Math.max(12, box.y - tag.offsetHeight - 12)}px)`;
    moved();
    for (const listener of listeners) listener();
  };
  const set = (next: Crop): void => {
    const { scale, left, top } = fit();
    // Only the part of the photograph that is on screen can be taken.
    const low = { x: -left / scale, y: -top / scale };
    const high = { x: (bench.clientWidth - left) / scale, y: (bench.clientHeight - top) / scale };
    const w = clamp(next.w, SMALLEST, high.x - low.x);
    const h = clamp(next.h, SMALLEST, high.y - low.y);
    crop = { x: clamp(next.x, low.x, high.x - w), y: clamp(next.y, low.y, high.y - h), w, h };
    draw();
  };

  const at = (event: PointerEvent): { x: number; y: number } => {
    const box = bench.getBoundingClientRect();
    const { scale, left, top } = fit();
    return { x: (event.clientX - box.left - left) / scale, y: (event.clientY - box.top - top) / scale };
  };
  let grip: { x: number; y: number; crop: Crop | null } | null = null;
  bench.addEventListener('pointerdown', event => {
    if (event.target instanceof Element && event.target.closest('#tag')) return;
    const inside = event.target === pick;
    // A finger on the photograph scrolls the page. On the frame it moves the frame.
    if (event.pointerType === 'touch' && !inside) return;
    grip = { ...at(event), crop: inside ? { ...crop } : null };
    bench.setPointerCapture(event.pointerId);
    hint.hidden = true;
  });
  bench.addEventListener('pointermove', event => {
    if (!grip) return;
    const here = at(event);
    if (grip.crop) set({ ...grip.crop, x: grip.crop.x + here.x - grip.x, y: grip.crop.y + here.y - grip.y });
    else if (Math.hypot(here.x - grip.x, here.y - grip.y) > 6) {
      set({ x: Math.min(here.x, grip.x), y: Math.min(here.y, grip.y), w: Math.abs(here.x - grip.x), h: Math.abs(here.y - grip.y) });
    }
  });
  const drop = (): void => { grip = null; };
  bench.addEventListener('pointerup', drop);
  bench.addEventListener('pointercancel', drop);
  pick.addEventListener('keydown', event => {
    const step = { ArrowLeft: [-16, 0], ArrowRight: [16, 0], ArrowUp: [0, -16], ArrowDown: [0, 16] }[event.key];
    if (!step) return;
    event.preventDefault();
    const [dx = 0, dy = 0] = step;
    set(event.shiftKey ? { ...crop, w: crop.w + dx, h: crop.h + dy } : { ...crop, x: crop.x + dx, y: crop.y + dy });
  });
  save.addEventListener('click', () => {
    const canvas = document.createElement('canvas');
    canvas.width = Math.round(crop.w);
    canvas.height = Math.round(crop.h);
    canvas.getContext('2d')?.drawImage(image, crop.x, crop.y, crop.w, crop.h, 0, 0, canvas.width, canvas.height);
    canvas.toBlob(blob => {
      if (!blob) { save.textContent = 'Could not save'; return; }
      const link = document.createElement('a');
      link.href = URL.createObjectURL(blob);
      link.download = 'workshop.png';
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 1000);
      save.textContent = `Saved, ${Math.round(blob.size / 1024)} KB`;
      setTimeout(() => { save.textContent = 'Save PNG'; }, 2400);
    }, 'image/png');
  });
  new ResizeObserver(() => set(crop)).observe(bench);
  set(crop);
  return { image, crop: () => crop, onChange: listener => { listeners.push(listener); } };
}
