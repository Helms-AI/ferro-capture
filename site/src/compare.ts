import { clamp, find } from './find';

export function startCompare(): void {
  const pair = find('#pair', HTMLElement);
  const split = find('#split', HTMLInputElement);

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

  place(50);
}
