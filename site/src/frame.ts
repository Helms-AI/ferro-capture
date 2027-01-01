import { clamp, find } from './find';
import { reducedMotion } from './motion';

interface Box { x: number; y: number; w: number; h: number }

/** One capture frame travels down the page and settles on each thing worth looking at. Returns a function that redraws it. */
export function startFrame(): () => void {
  const frame = find('#frame', HTMLDivElement);
  const corners = [...frame.children].filter((child): child is HTMLElement => child instanceof HTMLElement);
  const targets = [find('#pick', HTMLDivElement), ...document.querySelectorAll<HTMLElement>('#loupe, [data-frame]')];
  let queued = false;

  const draw = (): void => {
    queued = false;
    const boxes: Box[] = targets.map(target => {
      const r = target.getBoundingClientRect();
      const room = target.id === 'pick' ? 0 : 14;
      return { x: r.left - room, y: r.top - room, w: r.width + room * 2, h: r.height + room * 2 };
    });
    // How far each target is from the middle of the screen. The frame belongs to the two around it.
    const end = document.documentElement.scrollHeight - innerHeight - scrollY;
    // The page can end before the last target reaches the middle, so that target counts as reached at the end.
    const centers = boxes.map(box => Math.min(box.y + box.h / 2 - innerHeight / 2, end));
    let next = centers.findIndex(center => center > 0);
    if (next < 0) next = centers.length - 1;
    const from = Math.max(0, next - 1);
    const a = boxes[from];
    const b = boxes[next];
    if (!a || !b) return;
    const gap = (centers[next] ?? 0) - (centers[from] ?? 0);
    const raw = gap > 0 ? clamp(-(centers[from] ?? 0) / gap, 0, 1) : 0;
    // It rests on a target for the first and last third, and moves in between.
    const t = reducedMotion.matches ? Math.round(raw) : ((x: number): number => x * x * (3 - 2 * x))(clamp((raw - 0.3) / 0.4, 0, 1));
    const mix = (p: number, q: number): number => p + (q - p) * t;
    const box: Box = { x: mix(a.x, b.x), y: mix(a.y, b.y), w: mix(a.w, b.w), h: mix(a.h, b.h) };
    const places = [[box.x, box.y, 1, 1], [box.x + box.w, box.y, -1, 1], [box.x + box.w, box.y + box.h, -1, -1], [box.x, box.y + box.h, 1, -1]] as const;
    corners.forEach((corner, index) => {
      const place = places[index];
      if (place) corner.style.transform = `translate3d(${place[0].toFixed(1)}px, ${place[1].toFixed(1)}px, 0) scale(${place[2]}, ${place[3]})`;
    });
    frame.dataset['ready'] = '';
  };
  const queue = (): void => { if (!queued) { queued = true; requestAnimationFrame(draw); } };
  addEventListener('scroll', queue, { passive: true });
  addEventListener('resize', queue);
  new ResizeObserver(queue).observe(document.body);
  draw();
  return queue;
}
