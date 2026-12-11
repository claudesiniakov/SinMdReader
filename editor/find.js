import { StateEffect, StateField } from '@codemirror/state';
import { Decoration, EditorView } from '@codemirror/view';

const updateMarks = StateEffect.define();
const matchMark = Decoration.mark({ class: 'find-match' });
const currentMark = Decoration.mark({ class: 'find-current' });

export const documentFindMarks = StateField.define({
  create: () => Decoration.none,
  update(marks, transaction) {
    for (const effect of transaction.effects) {
      if (effect.is(updateMarks)) return effect.value;
    }
    return marks.map(transaction.changes);
  },
  provide: field => EditorView.decorations.from(field),
});

function literalMatches(text, query) {
  const escaped = query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  return [...text.matchAll(new RegExp(escaped, 'giu'))].map(match => ({
    from: match.index,
    to: match.index + match[0].length,
  }));
}

function textRanges(root, query) {
  const ranges = [];
  let parts = [];
  let text = '';

  function finishBlock() {
    for (const { from, to } of literalMatches(text, query)) {
      const start = parts.find(part => part.to > from);
      const end = parts.find(part => part.to >= to);
      const range = document.createRange();
      range.setStart(start.node, from - start.from);
      range.setEnd(end.node, to - end.from);
      ranges.push(range);
    }
    parts = [];
    text = '';
  }

  function visit(node) {
    if (node.nodeType === Node.TEXT_NODE) {
      const from = text.length;
      text += node.data;
      if (text.length > from) parts.push({ node, from, to: text.length });
      return;
    }
    if (node.nodeType !== Node.ELEMENT_NODE ||
        node.matches('script, style, svg, pre.diagram, [hidden], [aria-hidden="true"]')) return;

    const boundary = node.matches('p, h1, h2, h3, h4, h5, h6, pre, li, th, td, div, blockquote, br, hr');
    if (boundary) finishBlock();
    for (const child of node.childNodes) visit(child);
    if (boundary) finishBlock();
  }

  visit(root);
  finishBlock();
  return ranges;
}

export function createDocumentFind(cm, preview, visual, visualScroll, report) {
  let query = '';
  let mode = 'read';
  let matches = [];
  let current = -1;
  let fallbackSelection;

  function clearHighlights() {
    globalThis.CSS?.highlights?.delete('sinmd-find-matches');
    globalThis.CSS?.highlights?.delete('sinmd-find-current');
    if (fallbackSelection) {
      const selection = window.getSelection();
      if (selection?.rangeCount === 1) {
        const selected = selection.getRangeAt(0);
        if (selected.compareBoundaryPoints(Range.START_TO_START, fallbackSelection) === 0 &&
            selected.compareBoundaryPoints(Range.END_TO_END, fallbackSelection) === 0) {
          selection.removeAllRanges();
        }
      }
      fallbackSelection = undefined;
    }
  }

  function showResult(reveal) {
    clearHighlights();
    if (mode === 'source') {
      const marks = matches.map(({ from, to }, index) => (index === current ? currentMark : matchMark).range(from, to));
      const effects = [updateMarks.of(Decoration.set(marks))];
      if (reveal && current >= 0) effects.push(EditorView.scrollIntoView(matches[current].from, { y: 'center' }));
      cm.dispatch({ effects });
    } else {
      if (cm.state.field(documentFindMarks).size) cm.dispatch({ effects: updateMarks.of(Decoration.none) });
      const active = matches[current];
      if (active && globalThis.CSS?.highlights && typeof Highlight === 'function') {
        const other = new Highlight();
        matches.forEach((range, index) => { if (index !== current) other.add(range); });
        CSS.highlights.set('sinmd-find-matches', other);
        CSS.highlights.set('sinmd-find-current', new Highlight(active));
      } else if (active && reveal) {
        const selection = window.getSelection();
        selection?.removeAllRanges();
        selection?.addRange(active);
        fallbackSelection = active;
      }
      if (active && reveal) {
        const scroller = mode === 'read' ? document.scrollingElement : visualScroll;
        const area = mode === 'read' ? { top: 0, bottom: window.innerHeight } : scroller.getBoundingClientRect();
        const rect = active.getBoundingClientRect();
        if (rect.top < area.top || rect.bottom > area.bottom) {
          scroller.scrollBy({ top: rect.top - area.top - (area.bottom - area.top) / 2 });
        }
      }
    }
    report({ query, position: current + 1, total: matches.length });
  }

  function refresh(nextMode, reveal) {
    mode = nextMode;
    matches = !query ? [] : mode === 'source'
      ? literalMatches(cm.state.doc.toString(), query)
      : textRanges(mode === 'read' ? preview : visual, query);
    current = matches.length ? Math.max(0, Math.min(current, matches.length - 1)) : -1;
    showResult(reveal);
  }

  return {
    setQuery(value, nextMode) {
      if (query !== value) current = 0;
      query = value;
      refresh(nextMode, true);
    },
    refresh(nextMode) {
      if (query) refresh(nextMode, false);
    },
    move(offset) {
      if (!matches.length) return;
      current = (current + offset + matches.length) % matches.length;
      showResult(true);
    },
  };
}
