// Removes hesitation sounds and stutters from a transcript before anyone sees
// it. Only standalone filler tokens and immediate repeats are removed; words
// that carry meaning are kept, including Darija "ah"/"eh" (yes) and common
// meaningful repetitions such as "shwiya shwiya" (slowly).

const latinFillers = new RegExp(
  '^(?:' + [
    'u+h+', 'u+m+', 'u+h+m+', 'e+r+m+', 'e+r{2,}', 'h+m+', 'm{2,}', 'm+h+m+', 'a{2,}h*', 'a+h{2,}',
    'e{2,}h*', 'e+h{2,}', 'o{2,}h*', 'e+u+h+', 'h+e+u+', 'eu{2,}', 'u{2,}h*', 'h+u+h+', 'h+u+m+',
  ].join('|') + ')$',
  'u',
);

const arabicFillers = new RegExp(
  '^(?:' + [
    // Never bare "اه" (yes), "أم" (or) or "أهم" (most important).
    '[اأإآ]*م{3,}', '[اأإآ]+م{2,}', '[اأإآ]{2,}ه*', 'ه{2,}م*', '[اأإ]ه{2,}', 'آ{2,}',
  ].join('|') + ')$',
  'u',
);

// Repetitions that mean something (emphasis, "one by one", "slowly").
const meaningfulRepeats = new Set([
  'shwiya', 'chwiya', 'shwia', 'chwia', 'bshwiya', 'bchwiya', 'b7al', 'wahed', 'wa7ed', 'wahd',
  'doucement', 'petit', 'très', 'tres', 'very', 'bye', 'bla', 'non', 'no', 'la', 'yes', 'oui', 'iyeh', 'ah',
  'شوية', 'بشوية', 'واحد', 'لا', 'بزاف', 'bzaf', 'bezzaf', 'step',
]);

const sentenceEnd = /[.!?؟]+$/u;

type Token = { lead: string; core: string; trail: string };

function split(raw: string): Token {
  const match = /^([^\p{L}\p{N}]*)(.*?)([^\p{L}\p{N}]*)$/su.exec(raw);
  return match ? { lead: match[1], core: match[2], trail: match[3] } : { lead: '', core: raw, trail: '' };
}

function key(core: string): string {
  return core.normalize('NFC').toLowerCase().replace(/[\u064B-\u0652\u0640]/gu, '');
}

export function isFiller(core: string): boolean {
  const word = key(core);
  if (!word) return false;
  return latinFillers.test(word) || arabicFillers.test(word);
}

export function cleanTranscript(raw: string): string {
  const tokens = raw.normalize('NFC').split(/\s+/u).filter(Boolean).map(split);
  const kept: Token[] = [];
  for (let index = 0; index < tokens.length; index++) {
    const token = tokens[index];
    if (!token.core) {
      // Lone punctuation: keep sentence ends only.
      const previous = kept.at(-1);
      if (previous && sentenceEnd.test(token.lead + token.trail) && !sentenceEnd.test(previous.trail)) {
        previous.trail = previous.trail.replace(/[,;:]+$/u, '') + (token.lead + token.trail).replace(/[^.!?؟]/gu, '');
      }
      continue;
    }
    if (isFiller(token.core)) {
      const previous = kept.at(-1);
      const ending = (token.trail.match(sentenceEnd) ?? [''])[0];
      if (previous && ending && !sentenceEnd.test(previous.trail)) {
        previous.trail = previous.trail.replace(/[,;:،]+$/u, '') + ending;
      } else if (previous && /[,،]/u.test(token.trail)) {
        // "to, um, pay": the commas only marked the hesitation.
        previous.trail = previous.trail.replace(/[,،]+$/u, '');
      }
      continue;
    }
    // Cut-off start of the next word: "to- tomorrow", "de- demain".
    const next = tokens[index + 1];
    if (token.trail === '-' && next && key(next.core).startsWith(key(token.core))) continue;
    // Stutter: the same word twice in a row.
    const previous = kept.at(-1);
    if (previous && key(previous.core) === key(token.core) && !meaningfulRepeats.has(key(token.core)) &&
        !sentenceEnd.test(previous.trail)) {
      previous.trail = token.trail || previous.trail;
      continue;
    }
    kept.push({ ...token });
  }

  let text = kept.map((token) => token.lead + token.core + token.trail).join(' ');
  text = text
    .replace(/\s+([,.!?؟;:،])/gu, '$1')
    .replace(/([,،;:])\1+/gu, '$1')
    .replace(/[,،;:]+([.!?؟])/gu, '$1')
    .replace(/([.!?؟])[,،;:]+/gu, '$1')
    .replace(/^[\s,.;:!?؟،-]+/u, '')
    .replace(/[\s,;:،-]+$/u, '')
    .replace(/\s{2,}/gu, ' ')
    .trim();
  return text;
}
