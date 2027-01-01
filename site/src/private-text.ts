import { find } from './find';

interface Rule { readonly name: string; readonly pattern: RegExp; readonly accepts?: (text: string) => boolean }

/** The check digit that payment cards carry. */
function hasValidCheckDigit(text: string): boolean {
  const digits = text.replace(/\D/g, '');
  if (digits.length < 13 || digits.length > 19) return false;
  const sum = [...digits].reverse().reduce((total, digit, index) => {
    const value = Number(digit) * (index % 2 === 1 ? 2 : 1);
    return total + (value > 9 ? value - 9 : value);
  }, 0);
  return sum % 10 === 0;
}

/** Copied from FerroCapture 0.4.0: PiiScanner and SmartRedactionEngine. */
const rules: readonly Rule[] = [
  { name: 'API key', pattern: /sk-(?:live|proj|test)-[A-Za-z0-9_-]{12,}/g },
  { name: 'cloud key', pattern: /AKIA[0-9A-Z]{16}/g },
  { name: 'GitHub token', pattern: /(?:ghp|gho|ghu|ghs)_[A-Za-z0-9]{20,}/g },
  { name: 'access token', pattern: /Bearer\s+[A-Za-z0-9._-]{16,}/g },
  { name: 'email address', pattern: /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g },
  { name: 'IP address', pattern: /\b(?:\d{1,3}\.){3}\d{1,3}\b/g },
  { name: 'amount', pattern: /(?:[$€£]\s?\d{1,3}(?:,\d{3})*(?:\.\d{2})?|(?:USD|EUR|GBP)\s+\d{1,3}(?:,\d{3})*(?:\.\d{2})?)/g },
  { name: 'internal host', pattern: /\b[a-zA-Z0-9][a-zA-Z0-9._-]*\.(?:internal|corp|local|lan|intranet)(?::\d{2,5})?\b/g },
  { name: 'sender line', pattern: /\b(?:from|to|cc|bcc|reply-to|sender)\s*:\s*\S+/gi },
  { name: 'ID number', pattern: /\b(?!000|666|9\d\d)\d{3}-(?!00)\d{2}-(?!0000)\d{4}\b/g },
  { name: 'payment card', pattern: /\b(?:\d[ -]?){13,19}\b/g, accepts: hasValidCheckDigit },
  { name: 'phone number', pattern: /(?:\+\d{1,3}[\s.-]?)?\(?\d{3}\)?[\s.-]\d{3}[\s.-]\d{4}\b/g }
];

interface Match { readonly start: number; readonly end: number; readonly name: string }

export function scan(text: string): Match[] {
  const all = rules.flatMap(rule => [...text.matchAll(rule.pattern)]
    .filter(match => match[0].length > 0 && (rule.accepts?.(match[0]) ?? true))
    .map((match): Match => ({ start: match.index, end: match.index + match[0].length, name: rule.name })));
  all.sort((a, b) => a.start - b.start || b.end - a.end);
  const kept: Match[] = [];
  for (const match of all) if (match.start >= (kept.at(-1)?.end ?? 0)) kept.push(match);
  return kept;
}

export function startPrivateText(): void {
  const text = find('#text', HTMLTextAreaElement);
  const blocks = find('#blocks', HTMLDivElement);
  const cover = find('#cover', HTMLButtonElement);
  const found = find('#found', HTMLParagraphElement);

  const draw = (): void => {
    const matches = scan(text.value);
    const parts: (string | HTMLElement)[] = [];
    let at = 0;
    for (const match of matches) {
      const block = document.createElement('mark');
      block.textContent = text.value.slice(match.start, match.end);
      parts.push(text.value.slice(at, match.start), block);
      at = match.end;
    }
    // The closing line break keeps an empty last line as tall as in the text field.
    blocks.replaceChildren(...parts, `${text.value.slice(at)}\n`);
    blocks.scrollTop = text.scrollTop;
    const names = [...new Set(matches.map(match => match.name))];
    found.textContent = matches.length === 0 ? 'Nothing private found.' : `Found ${matches.length}: ${names.join(', ')}.`;
    cover.disabled = matches.length === 0;
  };
  text.addEventListener('input', draw);
  text.addEventListener('scroll', () => { blocks.scrollTop = text.scrollTop; });
  cover.addEventListener('click', () => {
    const covered = cover.getAttribute('aria-pressed') !== 'true';
    cover.setAttribute('aria-pressed', String(covered));
    cover.textContent = covered ? 'Show it again' : 'Cover private text';
    blocks.classList.toggle('covered', covered);
  });
  draw();
}
