export function find<T extends Element>(selector: string, type: new () => T): T {
  const element = document.querySelector(selector);
  if (!(element instanceof type)) throw new Error(`missing ${selector}`);
  return element;
}

export const clamp = (value: number, low: number, high: number): number => Math.min(high, Math.max(low, value));
