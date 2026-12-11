import './style.css';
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
import { EditorState, EditorSelection, Compartment } from '@codemirror/state';
import { undo as cmUndo, redo as cmRedo } from '@codemirror/commands';
import { markdown as cmMarkdown, markdownLanguage } from '@codemirror/lang-markdown';
import { languages } from '@codemirror/language-data';
import { oneDark } from '@codemirror/theme-one-dark';

const $ = (id) => document.getElementById(id);
const host = window.webkit?.messageHandlers;

function post(type, payload = {}) {
  host?.sinmd?.postMessage({ type, ...payload });
}

/** Diagrams are drawn by the app (JavaScriptCore + CoreText), not in this page. */
async function drawDiagram(code, syntax) {
  if (!host?.diagrams) return { error: 'диаграммы недоступны' };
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

const state = { markdown: '', documentID: null, mode: 'wysiwyg', theme: 'light' };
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
    Placeholder.configure({ placeholder: 'Начните писать…' }),
    Markdown.configure({ html: true, tightLists: true, linkify: true, transformPastedText: true }),
  ],
  onUpdate() {
    if (loading) return;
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
const cm = new EditorView({
  parent: $('source'),
  state: EditorState.create({
    doc: '',
    extensions: [
      basicSetup,
      EditorView.lineWrapping,
      cmMarkdown({ base: markdownLanguage, codeLanguages: languages }),
      cmTheme.of([]),
      EditorView.updateListener.of((u) => {
        if (!u.docChanged || loading) return;
        setMarkdown(u.state.doc.toString());
      }),
    ],
  }),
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

let previewToken = 0;
async function renderPreview() {
  const token = ++previewToken;
  const el = $('preview');
  el.innerHTML = md.render(state.markdown);
  reportToc();
  for (const slot of [...el.querySelectorAll('pre.diagram')]) {
    const res = await drawDiagram(decodeURIComponent(slot.dataset.code), slot.dataset.syntax);
    if (token !== previewToken) return;
    if (res?.svg) {
      const box = document.createElement('div');
      box.className = 'diagram-svg';
      box.innerHTML = res.svg;
      slot.replaceWith(box);
    } else {
      slot.classList.add('diagram-error');
      slot.title = res?.error ?? 'не удалось нарисовать диаграмму';
    }
  }
  reportToc();
}

// ---------- Shared state ----------

function setMarkdown(text) {
  state.markdown = text;
  post('change', { documentID: state.documentID, markdown: text });
  reportToc();
}

function headingEls() {
  const root = state.mode === 'read' ? $('preview') : $('wysiwyg');
  return [...root.querySelectorAll('h1,h2,h3,h4,h5,h6')];
}

function reportToc() {
  let items;
  if (state.mode === 'source') {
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
    items = headingEls().map((el) => ({ level: +el.tagName[1], text: el.textContent.trim() || 'Без названия' }));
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

function cmWrap(before, after = before, placeholder = 'текст') {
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
  strike: () => cmWrap('~~'), code: () => cmWrap('`', '`', 'код'),
  quote: () => cmLinePrefix('> '), ul: () => cmLinePrefix('- '), ol: () => cmLinePrefix('1. '),
  task: () => cmLinePrefix('- [ ] '), codeblock: () => cmWrap('```\n', '\n```', 'код'),
  table: () => cmInsertBlock('| Колонка 1 | Колонка 2 |\n| --- | --- |\n|  |  |'),
  hr: () => cmInsertBlock('---'), undo: () => cmUndo(cm), redo: () => cmRedo(cm),
};

// ---------- API for the app ----------

window.sinmd = {
  load(markdown, documentID) {
    // Send delayed edits with the old document ID before loading the next tab.
    if (syncTimer) syncFromWysiwyg();
    state.documentID = documentID;
    loading = true;
    state.markdown = markdown;
    editor.commands.setContent(markdown);
    cm.dispatch({ changes: { from: 0, to: cm.state.doc.length, insert: markdown } });
    loading = false;
    wysiwygSource = markdown;
    wysiwygBaseline = editor.storage.markdown.getMarkdown();
    $('wysiwygScroll').scrollTop = 0;
    cm.scrollDOM.scrollTop = 0;
    if (state.mode === 'read') renderPreview();
    else reportToc();
  },

  setMode(mode) {
    if (syncTimer) syncFromWysiwyg();
    if (state.mode === 'source' && mode !== 'source') {
      loading = true;
      editor.commands.setContent(state.markdown);
      loading = false;
      wysiwygSource = state.markdown;
      wysiwygBaseline = editor.storage.markdown.getMarkdown();
    }
    state.mode = mode;
    editor.setEditable(mode === 'wysiwyg');
    $('preview').hidden = mode !== 'read';
    $('wysiwygScroll').hidden = mode !== 'wysiwyg';
    $('source').hidden = mode !== 'source';
    if (mode === 'read') renderPreview();
    else reportToc();
    if (mode === 'wysiwyg') editor.commands.focus();
    if (mode === 'source') cm.focus();
  },

  command(id) {
    if (state.mode === 'read') return;
    if (state.mode === 'source') {
      SOURCE[id]?.();
      return;
    }
    WY[id]?.(editor.chain().focus())?.run();
    if (syncTimer) syncFromWysiwyg();
  },

  link(href) {
    if (state.mode === 'source') return cmWrap('[', `](${href})`, 'ссылка');
    const chain = editor.chain().focus().extendMarkRange('link');
    if (!href) chain.unsetLink().run();
    else if (editor.state.selection.empty && !editor.isActive('link')) {
      chain.insertContent({ type: 'text', text: href, marks: [{ type: 'link', attrs: { href } }] }).run();
    } else chain.setLink({ href }).run();
  },

  goto(index) {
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

  setTheme(theme) {
    state.theme = theme;
    document.documentElement.dataset.theme = theme;
    cm.dispatch({ effects: cmTheme.reconfigure(theme === 'dark' ? oneDark : []) });
    if (state.mode === 'read') renderPreview();
  },
};

document.addEventListener('click', (e) => {
  const a = e.target.closest('a[href]');
  if (!a) return;
  e.preventDefault();
  post('open-link', { href: a.href });
});

window.sinmd.setMode('wysiwyg');
post('ready');
