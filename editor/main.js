import './style.css';
import readerStyles from './style.css?inline';
import { Editor } from '@tiptap/core';
import StarterKit from '@tiptap/starter-kit';
import CodeBlockLowlight from '@tiptap/extension-code-block-lowlight';
import { TableKit } from '@tiptap/extension-table';
import { TaskList, TaskItem } from '@tiptap/extension-list';
import Image from '@tiptap/extension-image';
import { Placeholder } from '@tiptap/extensions';
import { Markdown } from 'tiptap-markdown';
import { createLowlight, common } from 'lowlight';
import hljs from 'highlight.js';
import MarkdownIt from 'markdown-it';

import { EditorView, basicSetup } from 'codemirror';
import { EditorState, EditorSelection, Compartment, Prec, Transaction } from '@codemirror/state';
import { keymap } from '@codemirror/view';
import { undo as cmUndo, redo as cmRedo } from '@codemirror/commands';
import { markdown as cmMarkdown, markdownLanguage } from '@codemirror/lang-markdown';
import { HighlightStyle, syntaxHighlighting } from '@codemirror/language';
import { languages } from '@codemirror/language-data';
import { oneDark } from '@codemirror/theme-one-dark';
import { tags } from '@lezer/highlight';
import { createDocumentFind, documentFindMarks } from './find.js';
import { createDocumentWidthControls } from './document-width.js';

const $ = (id) => document.getElementById(id);
const host = window.webkit?.messageHandlers;
const language = new URLSearchParams(location.search).get('lang') === 'en' ? 'en' : 'ru';
const labels = language === 'en' ? {
  diagramUnavailable: 'Diagram rendering is unavailable',
  diagramFailed: 'Couldn’t render the diagram',
  placeholder: 'Start writing…',
  untitled: 'Untitled',
  text: 'text',
  code: 'code',
  link: 'link',
  table: '| Column 1 | Column 2 |\n| --- | --- |\n|  |  |',
  tabChanged: 'The active tab has changed',
  leftEdge: 'Left edge of the document',
  rightEdge: 'Right edge of the document',
  widthHint: 'Text width. Double-click to restore the default width.',
} : {
  diagramUnavailable: 'диаграммы недоступны',
  diagramFailed: 'не удалось нарисовать диаграмму',
  placeholder: 'Начните писать…',
  untitled: 'Без названия',
  text: 'текст',
  code: 'код',
  link: 'ссылка',
  table: '| Колонка 1 | Колонка 2 |\n| --- | --- |\n|  |  |',
  tabChanged: 'Вкладка уже переключена',
  leftEdge: 'Левая граница документа',
  rightEdge: 'Правая граница документа',
  widthHint: 'Ширина текста. Двойной щелчок возвращает исходную ширину',
};

document.documentElement.lang = language;
for (const handle of $('documentWidth').querySelectorAll('button')) {
  handle.setAttribute('aria-label', handle.dataset.side === 'left' ? labels.leftEdge : labels.rightEdge);
  handle.title = labels.widthHint;
}

function post(type, payload = {}) {
  host?.sinmd?.postMessage({ type, ...payload });
}

const documentWidth = createDocumentWidthControls({
  controls: $('documentWidth'),
  preview: $('preview'),
  editor: $('wysiwyg'),
  editorScroll: $('wysiwygScroll'),
  onChange: (width) => post('document-width', { width }),
});

/** Diagrams are drawn by the app (JavaScriptCore + CoreText), not in this page. */
async function drawDiagram(code, syntax) {
  if (!host?.diagrams) return { error: labels.diagramUnavailable };
  try {
    return await host.diagrams.postMessage({ code, syntax });
  } catch (e) {
    return { error: String(e?.message ?? e) };
  }
}

const SYNTAXES = {
  mermaid: 'mermaid', plantuml: 'plantuml', puml: 'plantuml', uml: 'plantuml',
  dot: 'dot', graphviz: 'dot', d2: 'd2', dbml: 'dbml',
  structurizr: 'structurizr', c4: 'structurizr', wardley: 'wardley',
};

function diagramSyntax(language) {
  const key = (language || '').toLowerCase();
  return Object.hasOwn(SYNTAXES, key) ? SYNTAXES[key] : undefined;
}

function diagramFence(code) {
  const length = (code.match(/`+/g) ?? []).reduce((max, run) => Math.max(max, run.length + 1), 3);
  return '`'.repeat(length);
}

const DiagramCodeBlock = CodeBlockLowlight.extend({
  addStorage() {
    return {
      ...this.parent?.(),
      markdown: {
        serialize(state, node) {
          const language = node.attrs.language || '';
          const fence = diagramSyntax(language) ? diagramFence(node.textContent) : '```';
          state.write(fence + language + '\n');
          state.text(node.textContent, false);
          state.ensureNewLine();
          state.write(fence);
          state.closeBlock(node);
        },
      },
    };
  },
});

const state = { markdown: '', documentID: null, autosave: false, plainText: false, mode: 'wysiwyg', theme: 'light', style: 'white' };
let loading = false;
let syncTimer = 0;

// ---------- Visual editor ----------

const editor = new Editor({
  element: $('wysiwyg'),
  extensions: [
    StarterKit.configure({ codeBlock: false, link: { openOnClick: false, autolink: true } }),
    DiagramCodeBlock.configure({ lowlight: createLowlight(common), defaultLanguage: 'plaintext' }),
    TableKit.configure({ table: { resizable: false } }),
    TaskList,
    TaskItem.configure({ nested: true }),
    Image,
    Placeholder.configure({ placeholder: labels.placeholder }),
    Markdown.configure({ html: true, tightLists: true, linkify: true, transformPastedText: true }),
  ],
  onUpdate() {
    if (loading || state.mode !== 'wysiwyg') return;
    if (state.autosave) {
      syncFromWysiwyg();
      return;
    }
    clearTimeout(syncTimer);
    syncTimer = setTimeout(syncFromWysiwyg, 200);
  },
  onSelectionUpdate: reportMarks,
  onTransaction: reportMarks,
});

// The serializer never round-trips markdown byte for byte, and Tiptap may add
// normalizing transactions after a load. Comparing with the serialization taken
// at load time keeps an untouched document unchanged on disk.
let wysiwygSource = '';
let wysiwygBaseline = '';

function syncFromWysiwyg() {
  clearTimeout(syncTimer);
  syncTimer = 0;
  const md = editor.storage.markdown.getMarkdown();
  setMarkdown(md === wysiwygBaseline ? wysiwygSource : md);
}

// ---------- Markdown source ----------

const cmTheme = new Compartment();
const paletteHighlighting = syntaxHighlighting(HighlightStyle.define([
  { tag: tags.heading, color: 'var(--accent)', fontWeight: 'bold' },
  { tag: tags.keyword, color: 'var(--hl-keyword)' },
  { tag: tags.string, color: 'var(--hl-string)' },
  { tag: [tags.number, tags.bool], color: 'var(--hl-number)' },
  { tag: tags.comment, color: 'var(--hl-comment)', fontStyle: 'italic' },
  { tag: tags.function(tags.variableName), color: 'var(--hl-title)' },
  { tag: tags.attributeName, color: 'var(--hl-attr)' },
  { tag: [tags.typeName, tags.className], color: 'var(--hl-type, var(--hl-built))' },
  { tag: [tags.link, tags.url], color: 'var(--editor-link, var(--hl-built))' },
  { tag: tags.strong, fontWeight: 'bold' },
  { tag: tags.emphasis, fontStyle: 'italic' },
  { tag: tags.strikethrough, textDecoration: 'line-through' },
]));

function paletteSourceTheme(dark) {
  return [
    EditorView.theme({
      '.cm-content': { caretColor: 'var(--accent)' },
      '.cm-cursor, .cm-dropCursor': { borderLeftColor: 'var(--accent)' },
      '&.cm-focused .cm-selectionBackground, .cm-selectionBackground': {
        background: 'var(--editor-selection, var(--border))',
      },
    }, { dark }),
    paletteHighlighting,
  ];
}

const lightSourcePalette = paletteSourceTheme(false);
const darkSourcePalette = paletteSourceTheme(true);

function sourceTheme(theme, style) {
  if (style === 'github-light') return lightSourcePalette;
  if (style === 'dracula' || style === 'bluloco-dark') return darkSourcePalette;
  return theme === 'dark' ? oneDark : undefined;
}

function sourceState(text = '', plainText = false) {
  return EditorState.create({
    doc: text,
    extensions: [
      basicSetup,
      Prec.highest(keymap.of([{ key: 'Mod-f', run: () => true }])),
      documentFindMarks,
      ...(plainText ? [] : [EditorView.lineWrapping, cmMarkdown({ base: markdownLanguage, codeLanguages: languages })]),
      cmTheme.of(sourceTheme(state.theme, state.style) ?? []),
      EditorView.updateListener.of((u) => {
        if (!u.docChanged || loading) return;
        setMarkdown(u.state.doc.toString());
      }),
    ],
  });
}
const cm = new EditorView({ parent: $('source'), state: sourceState() });

const finder = createDocumentFind(cm, $('preview'), $('wysiwyg'), $('wysiwygScroll'), result => {
  post('find-results', { documentID: state.documentID, ...result });
});

// ---------- Reading mode ----------

const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

const md = new MarkdownIt({
  html: true,
  linkify: true,
  highlight(code, lang) {
    const syntax = diagramSyntax(lang);
    if (syntax) {
      return `<pre class="diagram" data-syntax="${syntax}" data-code="${encodeURIComponent(code)}">${esc(code)}</pre>`;
    }
    if (lang && hljs.getLanguage(lang)) {
      try {
        return `<pre><code class="hljs language-${esc(lang)}">${hljs.highlight(code, { language: lang }).value}</code></pre>`;
      } catch {}
    }
    return `<pre><code class="hljs">${esc(code)}</code></pre>`;
  },
});

const headingSelector = 'h1,h2,h3,h4,h5,h6';
const anchorSelector = '[id], a[name]';

function assignHeadingAnchors(container) {
  const taken = new Set();
  for (const element of container.querySelectorAll(anchorSelector)) {
    if (element.id) taken.add(element.id);
    const name = element.getAttribute('name');
    if (name) taken.add(name);
  }
  for (const heading of container.querySelectorAll(headingSelector)) {
    if (heading.id) continue;
    const base = heading.textContent.trim().normalize('NFC').toLowerCase()
      .replace(/[^\p{L}\p{M}\p{N}\s_-]/gu, '').replace(/\s+/g, '-');
    if (!base) continue;
    let id = base;
    for (let suffix = 1; taken.has(id); suffix++) id = base + '-' + suffix;
    heading.id = id;
    taken.add(id);
  }
}

let previewToken = 0;
let previewReady = Promise.resolve();
let fragmentRequest = 0;

function renderPreview() {
  const token = ++previewToken;
  const el = $('preview');
  el.innerHTML = md.render(state.markdown);
  assignHeadingAnchors(el);
  reportToc();
  finder.refresh(state.mode);
  previewReady = renderDiagrams(el, () => token === previewToken).then(() => {
    if (token === previewToken) reportToc();
  });
}

async function renderDiagrams(container, isCurrent = () => true) {
  for (const slot of container.querySelectorAll('pre.diagram')) {
    const res = await drawDiagram(decodeURIComponent(slot.dataset.code), slot.dataset.syntax);
    if (!isCurrent()) return;
    if (res?.svg) {
      const box = container.ownerDocument.createElement('div');
      box.className = 'diagram-svg';
      box.innerHTML = res.svg;
      slot.replaceWith(box);
    } else {
      slot.classList.add('diagram-error');
      slot.title = res?.error ?? labels.diagramFailed;
    }
  }
}

// ---------- Shared state ----------

function setMarkdown(text) {
  state.markdown = text;
  post('change', { documentID: state.documentID, markdown: text });
  reportToc();
  queueMicrotask(() => finder.refresh(state.mode));
}

function headingEls() {
  const root = state.mode === 'read' ? $('preview') : $('wysiwyg');
  return [...root.querySelectorAll(headingSelector)];
}

function reportToc() {
  let items;
  if (state.plainText) {
    items = [];
  } else if (state.mode === 'source') {
    items = [];
    let fence = null;
    for (let n = 1; n <= cm.state.doc.lines; n++) {
      const line = cm.state.doc.line(n).text;
      const f = line.match(/^\s{0,3}(`{3,}|~{3,})/);
      if (f) {
        if (!fence) fence = f[1][0];
        else if (f[1][0] === fence) fence = null;
        continue;
      }
      if (fence) continue;
      const m = line.match(/^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$/);
      if (m) items.push({ level: m[1].length, text: m[2].replace(/[*_`~]/g, ''), line: n });
    }
  } else {
    items = headingEls().map((el) => ({ level: +el.tagName[1], text: el.textContent.trim() || labels.untitled }));
  }
  post('toc', { items });
}

function reportMarks() {
  if (state.mode !== 'wysiwyg') return;
  const marks = [];
  const checks = {
    h1: ['heading', { level: 1 }], h2: ['heading', { level: 2 }], h3: ['heading', { level: 3 }],
    p: ['paragraph'], bold: ['bold'], italic: ['italic'], strike: ['strike'], code: ['code'],
    link: ['link'], quote: ['blockquote'], ul: ['bulletList'], ol: ['orderedList'],
    task: ['taskList'], codeblock: ['codeBlock'],
  };
  for (const [id, args] of Object.entries(checks)) {
    if (editor.isActive(...args)) marks.push(id);
  }
  post('marks', { marks });
}

// ---------- Commands ----------

const WY = {
  h1: (c) => c.toggleHeading({ level: 1 }),
  h2: (c) => c.toggleHeading({ level: 2 }),
  h3: (c) => c.toggleHeading({ level: 3 }),
  p: (c) => c.setParagraph(),
  bold: (c) => c.toggleBold(),
  italic: (c) => c.toggleItalic(),
  strike: (c) => c.toggleStrike(),
  code: (c) => c.toggleCode(),
  quote: (c) => c.toggleBlockquote(),
  ul: (c) => c.toggleBulletList(),
  ol: (c) => c.toggleOrderedList(),
  task: (c) => c.toggleTaskList(),
  codeblock: (c) => c.toggleCodeBlock(),
  table: (c) => c.insertTable({ rows: 3, cols: 3, withHeaderRow: true }),
  hr: (c) => c.setHorizontalRule(),
  undo: (c) => c.undo(),
  redo: (c) => c.redo(),
};

function cmWrap(before, after = before, placeholder = labels.text) {
  const s = cm.state;
  cm.dispatch(s.changeByRange((r) => {
    const sel = s.sliceDoc(r.from, r.to);
    if (sel.startsWith(before) && sel.endsWith(after) && sel.length >= before.length + after.length) {
      const inner = sel.slice(before.length, sel.length - after.length);
      return { changes: { from: r.from, to: r.to, insert: inner }, range: EditorSelection.range(r.from, r.from + inner.length) };
    }
    const body = sel || placeholder;
    return {
      changes: { from: r.from, to: r.to, insert: before + body + after },
      range: EditorSelection.range(r.from + before.length, r.from + before.length + body.length),
    };
  }));
  cm.focus();
}

const BLOCK_PREFIX = /^(#{1,6}\s+|>\s?|[-*+]\s+\[[ xX]\]\s+|[-*+]\s+|\d+[.)]\s+)/;

function cmLinePrefix(prefix) {
  const s = cm.state;
  const changes = [];
  const seen = new Set();
  for (const r of s.selection.ranges) {
    for (let n = s.doc.lineAt(r.from).number; n <= s.doc.lineAt(r.to).number; n++) {
      if (seen.has(n)) continue;
      seen.add(n);
      const line = s.doc.line(n);
      const had = line.text.match(BLOCK_PREFIX)?.[0] ?? '';
      const insert = had.trimEnd() === prefix.trimEnd() ? '' : prefix;
      changes.push({ from: line.from, to: line.from + had.length, insert });
    }
  }
  cm.dispatch({ changes });
  cm.focus();
}

function cmInsertBlock(text) {
  const s = cm.state;
  const cursorLine = s.doc.lineAt(s.selection.main.head);
  const codeBlock = md.parse(s.doc.toString(), {}).find(({ type, map }) =>
    (type === 'fence' || type === 'code_block') && map[0] < cursorLine.number && cursorLine.number <= map[1]);
  const line = codeBlock ? s.doc.line(codeBlock.map[1]) : cursorLine;
  const pre = line.text.trim() ? '\n\n' : '';
  const pos = line.text.trim() ? line.to : line.from;
  cm.dispatch({ changes: { from: pos, insert: pre + text + '\n' }, selection: { anchor: pos + pre.length + text.length + 1 } });
  cm.focus();
}

const SOURCE = {
  h1: () => cmLinePrefix('# '), h2: () => cmLinePrefix('## '), h3: () => cmLinePrefix('### '),
  p: () => cmLinePrefix(''), bold: () => cmWrap('**'), italic: () => cmWrap('*'),
  strike: () => cmWrap('~~'), code: () => cmWrap('`', '`', labels.code),
  quote: () => cmLinePrefix('> '), ul: () => cmLinePrefix('- '), ol: () => cmLinePrefix('1. '),
  task: () => cmLinePrefix('- [ ] '), codeblock: () => cmWrap('```\n', '\n```', labels.code),
  table: () => cmInsertBlock(labels.table),
  hr: () => cmInsertBlock('---'), undo: () => cmUndo(cm), redo: () => cmRedo(cm),
};

// ---------- API for the app ----------

function showMode() {
  const editable = state.mode === 'wysiwyg';
  if (editor.isEditable !== editable) editor.setEditable(editable);
  $('preview').hidden = state.mode !== 'read';
  $('wysiwygScroll').hidden = state.mode !== 'wysiwyg';
  $('source').hidden = state.mode !== 'source';
  documentWidth.setMode(state.mode);
  if (state.mode === 'read') renderPreview();
  else {
    reportToc();
    finder.refresh(state.mode);
  }
}

window.sinmd = {
  load(markdown, documentID, isNote, plainText = false, mode = state.mode) {
    // Send delayed edits with the old document ID before loading the next tab.
    if (syncTimer) syncFromWysiwyg();
    if (state.documentID !== documentID) {
      clearLinkHover();
      fragmentRequest++;
      finder.setQuery('', state.mode);
    }
    const wasPlainText = state.plainText;
    state.documentID = documentID;
    state.autosave = isNote;
    state.plainText = plainText;
    state.mode = plainText ? 'source' : mode;
    loading = true;
    state.markdown = markdown;
    if (!plainText) {
      editor.commands.setContent(markdown);
      wysiwygSource = markdown;
      wysiwygBaseline = editor.storage.markdown.getMarkdown();
    }
    if (plainText || wasPlainText) cm.setState(sourceState(markdown, plainText));
    else cm.dispatch({ changes: { from: 0, to: cm.state.doc.length, insert: markdown } });
    loading = false;
    $('wysiwygScroll').scrollTop = 0;
    cm.scrollDOM.scrollTop = 0;
    showMode();
    if (plainText) cm.requestMeasure();
  },

  setNoteAutosave(enabled, documentID) {
    if (state.documentID !== documentID) return;
    state.autosave = enabled;
    if (enabled && syncTimer) syncFromWysiwyg();
  },

  setMode(mode) {
    if (state.plainText) return;
    clearLinkHover();
    if (syncTimer) syncFromWysiwyg();
    if (mode === 'source' && state.mode !== 'source' && cm.state.doc.toString() !== state.markdown) {
      loading = true;
      try {
        cm.dispatch({
          changes: { from: 0, to: cm.state.doc.length, insert: state.markdown },
          annotations: Transaction.addToHistory.of(false),
        });
      } finally {
        loading = false;
      }
    }
    if (state.mode === 'source' && mode !== 'source') {
      loading = true;
      editor.commands.setContent(state.markdown);
      loading = false;
      wysiwygSource = state.markdown;
      wysiwygBaseline = editor.storage.markdown.getMarkdown();
    }
    state.mode = mode;
    showMode();
    if (mode === 'wysiwyg') editor.commands.focus();
    if (mode === 'source') cm.focus();
  },

  setFindQuery(query, documentID) {
    if (state.documentID === documentID) finder.setQuery(query, state.mode);
  },

  moveFind(offset, documentID) {
    if (state.documentID === documentID) finder.move(offset);
  },

  focusDocument() {
    if (state.mode === 'wysiwyg') editor.commands.focus();
    if (state.mode === 'source') cm.focus();
  },

  setDocumentFontSize(size) {
    if (!Number.isFinite(size) || size <= 0) return;
    document.documentElement.style.setProperty('--document-font-size', size + 'px');
    if (state.mode === 'source') cm.requestMeasure();
  },

  setDocumentWidth(width) {
    documentWidth.setWidth(width);
  },

  async printableHTML(documentID, title) {
    if (state.documentID !== documentID) throw new Error(labels.tabChanged);
    if (syncTimer) syncFromWysiwyg();

    const page = document.implementation.createHTMLDocument(title);
    page.documentElement.lang = document.documentElement.lang;
    page.documentElement.classList.add('print-document');

    const charset = page.createElement('meta');
    charset.setAttribute('charset', 'utf-8');
    const policy = page.createElement('meta');
    policy.httpEquiv = 'Content-Security-Policy';
    policy.content = "default-src 'none'; style-src 'unsafe-inline'; img-src data: sinmd: http: https:";
    const style = page.createElement('style');
    style.textContent = readerStyles;
    page.head.prepend(charset, policy, style);

    const documentBody = page.createElement('article');
    documentBody.className = 'prose';
    if (state.plainText) {
      const text = page.createElement('pre');
      text.textContent = state.markdown;
      documentBody.append(text);
    } else {
      documentBody.innerHTML = md.render(state.markdown);
      assignHeadingAnchors(documentBody);
    }
    page.body.append(documentBody);
    if (!state.plainText) await renderDiagrams(documentBody);
    return '<!doctype html>' + page.documentElement.outerHTML;
  },

  command(id) {
    if (state.plainText || state.mode === 'read') return;
    if (state.mode === 'source') {
      SOURCE[id]?.();
      return;
    }
    WY[id]?.(editor.chain().focus())?.run();
    if (syncTimer) syncFromWysiwyg();
  },

  link(href) {
    if (state.mode === 'source') return cmWrap('[', `](${href})`, labels.link);
    const chain = editor.chain().focus().extendMarkRange('link');
    if (!href) chain.unsetLink().run();
    else if (editor.state.selection.empty && !editor.isActive('link')) {
      chain.insertContent({ type: 'text', text: href, marks: [{ type: 'link', attrs: { href } }] }).run();
    } else chain.setLink({ href }).run();
  },

  goto(index) {
    if (state.plainText) return;
    if (state.mode === 'source') {
      reportToc();
      const headings = [];
      let fence = null;
      for (let n = 1; n <= cm.state.doc.lines; n++) {
        const line = cm.state.doc.line(n).text;
        const f = line.match(/^\s{0,3}(`{3,}|~{3,})/);
        if (f) { fence = fence && f[1][0] === fence ? null : (fence ?? f[1][0]); continue; }
        if (fence) continue;
        if (/^\s{0,3}#{1,6}\s+/.test(line)) headings.push(n);
      }
      const line = headings[index];
      if (!line) return;
      const pos = cm.state.doc.line(line).from;
      cm.dispatch({ selection: { anchor: pos }, effects: EditorView.scrollIntoView(pos, { y: 'start', yMargin: 16 }) });
      cm.focus();
      return;
    }
    const el = headingEls()[index];
    if (!el) return;
    const scroller = state.mode === 'read' ? document.scrollingElement : $('wysiwygScroll');
    scroller.scrollTop = el.offsetTop - 16;
  },

  async gotoFragment(fragment, documentID) {
    if (state.documentID !== documentID || state.mode !== 'read') return;
    const request = ++fragmentRequest;
    let rendering;
    do {
      rendering = previewReady;
      try { await rendering; } catch { /* The rendered text can still contain the anchor. */ }
      if (request !== fragmentRequest || state.documentID !== documentID || state.mode !== 'read') return;
    } while (rendering !== previewReady);

    if (!fragment) {
      document.scrollingElement.scrollTop = 0;
      return;
    }
    const anchors = [...$('preview').querySelectorAll(anchorSelector)];
    const target = anchors.find(node => node.id === fragment || node.getAttribute('name') === fragment)
      ?? anchors.find(node => node.id === fragment.normalize('NFC').toLowerCase());
    if (target) target.scrollIntoView({ block: 'start', inline: 'nearest' });
    else post('missing-fragment', { documentID, fragment });
  },

  insertDiagram(code, syntax, documentID) {
    const language = diagramSyntax(syntax);
    if (!language || state.documentID !== documentID || state.mode === 'read' || !code.trim()) return;
    if (state.mode === 'source') {
      const fence = diagramFence(code);
      const body = code.endsWith('\n') ? code : code + '\n';
      cmInsertBlock(fence + language + '\n' + body + fence);
      return;
    }
    const node = {
      type: 'codeBlock',
      attrs: { language },
      content: [{ type: 'text', text: code }],
    };
    const { $head } = editor.state.selection;
    const chain = editor.chain().focus();
    if ($head.parent.type.name === 'codeBlock') chain.insertContentAt($head.after(), node).run();
    else chain.insertContent(node).run();
    if (syncTimer) syncFromWysiwyg();
  },

  /** Used by the app's self-check to type into the visual editor. */
  insert(text) {
    editor.chain().focus('end').insertContent(text).run();
    syncFromWysiwyg();
  },

  setTheme(theme, style) {
    const previousSourceTheme = sourceTheme(state.theme, state.style);
    const nextSourceTheme = sourceTheme(theme, style);
    state.theme = theme;
    state.style = style;
    document.documentElement.dataset.theme = theme;
    document.documentElement.dataset.style = style;
    if (previousSourceTheme !== nextSourceTheme) {
      cm.dispatch({ effects: cmTheme.reconfigure(nextSourceTheme ?? []) });
    }
  },
};

let hoveredHref = null;
let pointerPosition = null;

function anchorHref(anchor) {
  return anchor?.getAttribute('href') ?? anchor?.getAttribute('xlink:href') ?? null;
}

function updateLinkHover(target) {
  const anchor = target?.closest?.('a');
  const root = state.mode === 'read' ? $('preview') : state.mode === 'wysiwyg' ? $('wysiwyg') : null;
  const href = anchor && root?.contains(anchor) ? anchorHref(anchor) : null;
  if (hoveredHref === href) return;
  hoveredHref = href;
  if (state.documentID) post('link-hover', { href, documentID: state.documentID, mode: state.mode });
}

function clearLinkHover() {
  pointerPosition = null;
  updateLinkHover(null);
}

function trackLinkHover(event) {
  pointerPosition = { x: event.clientX, y: event.clientY };
  updateLinkHover(event.target);
}

document.addEventListener('pointerover', trackLinkHover);
document.addEventListener('pointermove', trackLinkHover);
document.addEventListener('pointerout', (event) => {
  if (event.relatedTarget) updateLinkHover(event.relatedTarget);
  else clearLinkHover();
});
document.addEventListener('scroll', () => {
  if (pointerPosition) updateLinkHover(document.elementFromPoint(pointerPosition.x, pointerPosition.y));
}, true);
window.addEventListener('blur', clearLinkHover);

document.addEventListener('click', (e) => {
  const a = e.target.closest?.('a');
  if (!a) return;
  const raw = anchorHref(a);
  if (raw === null) return;
  const inReading = state.mode === 'read' && $('preview').contains(a);
  const href = !inReading && typeof a.href === 'string' ? a.href : raw;
  e.preventDefault();
  if (e.isTrusted) post('open-link', { href, documentID: state.documentID, inReading });
});

window.sinmd.setMode('wysiwyg');
post('ready');
