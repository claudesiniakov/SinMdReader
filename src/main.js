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

import { EditorView, basicSetup } from 'codemirror';
import { EditorState, EditorSelection, Compartment } from '@codemirror/state';
import { undo as cmUndo, redo as cmRedo } from '@codemirror/commands';
import { markdown as cmMarkdown, markdownLanguage } from '@codemirror/lang-markdown';
import { languages } from '@codemirror/language-data';
import { oneDark } from '@codemirror/theme-one-dark';

import {
  supportsFS, loadDemoProject, pickFolder, projectFromFiles,
  readFile, writeFile, createFile, findNode,
} from './files.js';

const $ = (id) => document.getElementById(id);

const state = {
  projects: [],
  current: null, // { project, node }
  markdown: '',
  savedMarkdown: '',
  mode: 'wysiwyg',
  expanded: new Set(),
  theme: localStorage.getItem('sinmd-theme') ||
    (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'),
};

// ---------- Editors ----------

let loading = false;
let syncTimer = 0;

const editor = new Editor({
  element: $('wysiwyg'),
  extensions: [
    StarterKit.configure({ codeBlock: false, link: { openOnClick: false, autolink: true } }),
    CodeBlockLowlight.configure({ lowlight: createLowlight(common), defaultLanguage: 'plaintext' }),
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
    // Serializing the whole document on every keystroke is costly for large files.
    syncTimer = setTimeout(syncFromWysiwyg, 200);
  },
  onSelectionUpdate: updateToolStates,
  onTransaction: updateToolStates,
});

// The serializer never round-trips markdown byte-for-byte, and Tiptap may append
// normalizing transactions after load. Comparing against the serialization taken at
// load time keeps untouched documents clean and preserves their original text.
let wysiwygSource = '';
let wysiwygBaseline = '';

function syncFromWysiwyg() {
  clearTimeout(syncTimer);
  syncTimer = 0;
  const md = editor.storage.markdown.getMarkdown();
  state.markdown = md === wysiwygBaseline ? wysiwygSource : md;
  refreshMeta();
}

function loadIntoWysiwyg(md) {
  loading = true;
  editor.commands.setContent(md);
  loading = false;
  wysiwygSource = md;
  wysiwygBaseline = editor.storage.markdown.getMarkdown();
}

const cmTheme = new Compartment();
const cm = new EditorView({
  parent: $('source'),
  state: EditorState.create({
    doc: '',
    extensions: [
      basicSetup,
      EditorView.lineWrapping,
      cmMarkdown({ base: markdownLanguage, codeLanguages: languages }),
      cmTheme.of(state.theme === 'dark' ? oneDark : []),
      EditorView.updateListener.of((u) => {
        if (!u.docChanged || loading) return;
        state.markdown = u.state.doc.toString();
        refreshMeta();
      }),
    ],
  }),
});
cm.scrollDOM.addEventListener('scroll', () => highlightActiveToc());

function loadIntoSource(md) {
  loading = true;
  cm.dispatch({ changes: { from: 0, to: cm.state.doc.length, insert: md } });
  loading = false;
}

// ---------- Modes ----------

function setMode(mode) {
  if (!state.current) {
    state.mode = mode;
    renderModeButtons();
    return;
  }
  if (syncTimer) syncFromWysiwyg();
  const prev = state.mode;
  if (prev === 'source' && mode !== 'source') loadIntoWysiwyg(state.markdown);
  // Use the stored markdown, not a re-serialization, so untouched files keep their formatting.
  if (mode === 'source' && prev !== 'source') loadIntoSource(state.markdown);
  state.mode = mode;
  editor.setEditable(mode === 'wysiwyg');
  applyView();
  refreshMeta(true);
  if (mode === 'wysiwyg') editor.commands.focus();
  if (mode === 'source') cm.focus();
}

function applyView() {
  const has = !!state.current;
  $('empty').hidden = has;
  $('editorScroll').hidden = !has || state.mode === 'source';
  $('source').hidden = !has || state.mode !== 'source';
  $('wysiwyg').classList.toggle('reading', state.mode === 'read');
  renderModeButtons();
  renderTools();
}

function renderModeButtons() {
  document.querySelectorAll('.modes button').forEach((b) =>
    b.classList.toggle('active', b.dataset.mode === state.mode));
}

// ---------- Documents ----------

const isDirty = () => !!state.current && state.markdown !== state.savedMarkdown;

function refreshTitle() {
  const t = $('docTitle');
  if (!state.current) {
    t.textContent = 'Нет открытого файла';
    $('saveBtn').disabled = true;
    document.title = 'SinMdReader';
    return;
  }
  const { project, node } = state.current;
  const dirty = isDirty();
  t.innerHTML = '';
  t.append(
    Object.assign(document.createElement('span'), { className: 'crumb', textContent: project.name + ' / ' }),
    Object.assign(document.createElement('span'), { textContent: node.path }),
  );
  if (dirty) t.append(Object.assign(document.createElement('span'), { className: 'dot', title: 'Не сохранено', textContent: '●' }));
  $('saveBtn').disabled = !dirty;
  document.title = `${dirty ? '● ' : ''}${node.name} — SinMdReader`;
}

let metaTimer = 0;
function refreshMeta(immediate = false) {
  refreshTitle();
  clearTimeout(metaTimer);
  const run = () => {
    renderToc();
    renderStatus();
  };
  if (immediate) run();
  else metaTimer = setTimeout(run, 120);
}

async function openFile(project, node) {
  if (state.current?.node === node) return;
  if (!(await confirmLeave())) return;
  try {
    const md = await readFile(project, node);
    state.current = { project, node };
    state.markdown = md;
    state.savedMarkdown = md;
    loadIntoWysiwyg(md);
    loadIntoSource(md);
    editor.setEditable(state.mode === 'wysiwyg');
    $('editorScroll').scrollTop = 0;
    cm.scrollDOM.scrollTop = 0;
    applyView();
    refreshMeta(true);
    renderProjects();
    localStorage.setItem('sinmd-last', JSON.stringify({ project: project.id, path: node.path }));
  } catch (e) {
    toast('Не удалось открыть файл: ' + e.message);
  }
}

async function save() {
  if (!state.current) return;
  if (syncTimer) syncFromWysiwyg();
  const content = state.markdown;
  try {
    const res = await writeFile(state.current.project, state.current.node, content);
    state.savedMarkdown = content;
    refreshMeta();
    toast(res === 'downloaded' ? 'Браузер не даёт писать в файл: скачана копия' : 'Сохранено');
  } catch (e) {
    toast('Ошибка сохранения: ' + e.message);
  }
}

async function confirmLeave() {
  if (syncTimer) syncFromWysiwyg();
  if (!isDirty()) return true;
  if (confirm(`Сохранить изменения в «${state.current.node.name}»?`)) {
    await save();
    return true;
  }
  return confirm('Закрыть файл без сохранения?');
}

// ---------- Projects panel ----------

function renderProjects() {
  const root = $('projects');
  root.innerHTML = '';
  for (const project of state.projects) {
    const wrap = document.createElement('div');
    wrap.className = 'project';
    const key = 'p:' + project.id;
    const open = !state.expanded.has('closed:' + key);
    const head = document.createElement('div');
    head.className = 'project-head' + (state.current?.project === project ? ' current' : '');
    head.innerHTML = `<span class="chev">${open ? '▾' : '▸'}</span><span class="pname"></span>
      <span class="badge"></span><button class="icon-btn tiny close" title="Закрыть проект">×</button>`;
    head.querySelector('.pname').textContent = project.name;
    head.querySelector('.badge').textContent =
      { fs: '', demo: 'демо', upload: 'только чтение' }[project.kind];
    head.addEventListener('click', (e) => {
      if (e.target.closest('.close')) return;
      state.expanded[open ? 'add' : 'delete']('closed:' + key);
      renderProjects();
    });
    head.querySelector('.close').addEventListener('click', () => closeProject(project));
    wrap.append(head);
    if (open) wrap.append(renderTree(project, project.root, 0));
    root.append(wrap);
  }
}

function renderTree(project, dir, depth) {
  const ul = document.createElement('ul');
  ul.className = 'tree';
  for (const node of dir.children) {
    const li = document.createElement('li');
    const row = document.createElement('div');
    row.className = 'row ' + node.kind;
    row.style.paddingLeft = 10 + depth * 14 + 'px';
    const key = project.id + ':' + node.path;
    if (node.kind === 'dir') {
      const open = state.expanded.has(key);
      row.innerHTML = `<span class="chev">${open ? '▾' : '▸'}</span><span class="ico">▤</span><span class="label"></span>`;
      row.querySelector('.label').textContent = node.name;
      row.addEventListener('click', () => {
        state.expanded[open ? 'delete' : 'add'](key);
        renderProjects();
      });
      li.append(row);
      if (open) li.append(renderTree(project, node, depth + 1));
    } else {
      if (state.current?.node === node) row.classList.add('active');
      row.innerHTML = `<span class="chev"></span><span class="ico">M↓</span><span class="label"></span>`;
      row.querySelector('.label').textContent = node.name.replace(/\.(md|markdown|mdown)$/i, '');
      row.title = node.path;
      row.addEventListener('click', () => openFile(project, node));
      li.append(row);
    }
    ul.append(li);
  }
  return ul;
}

async function closeProject(project) {
  if (state.current?.project === project) {
    if (!(await confirmLeave())) return;
    state.current = null;
    state.markdown = state.savedMarkdown = '';
    applyView();
    refreshMeta();
  }
  state.projects = state.projects.filter((p) => p !== project);
  renderProjects();
}

function addProject(project) {
  state.projects.push(project);
  state.expanded.add(project.id + ':' + (project.root.children.find((c) => c.kind === 'dir')?.path ?? ''));
  renderProjects();
  const first = findFirstFile(project.root);
  if (first) openFile(project, first);
}

function findFirstFile(dir) {
  const readme = dir.children.find((c) => c.kind === 'file' && /^readme\./i.test(c.name));
  if (readme) return readme;
  for (const c of dir.children) {
    if (c.kind === 'file') return c;
  }
  for (const c of dir.children) {
    const f = c.kind === 'dir' && findFirstFile(c);
    if (f) return f;
  }
  return null;
}

async function openFolder() {
  if (!supportsFS) {
    $('dirInput').click();
    return;
  }
  try {
    const project = await pickFolder();
    if (!project.root.children.length) toast('В папке нет Markdown-файлов');
    addProject(project);
  } catch (e) {
    if (e.name !== 'AbortError') toast('Не удалось открыть папку: ' + e.message);
  }
}

async function newFile() {
  const project = state.current?.project ?? state.projects[0];
  if (!project) return toast('Сначала откройте папку');
  const name = prompt(`Имя нового файла в «${project.name}»:`, 'Без названия.md');
  if (!name) return;
  try {
    const node = await createFile(project, name);
    if (!node) return;
    renderProjects();
    openFile(project, node);
  } catch (e) {
    toast('Не удалось создать файл: ' + e.message);
  }
}

// ---------- Tools panel ----------

const TOOLS = [
  { id: 'h1', label: 'H1', title: 'Заголовок 1' },
  { id: 'h2', label: 'H2', title: 'Заголовок 2' },
  { id: 'h3', label: 'H3', title: 'Заголовок 3' },
  { id: 'p', label: '¶', title: 'Обычный текст' },
  { id: 'bold', label: '<b>B</b>', title: 'Жирный (⌘B)' },
  { id: 'italic', label: '<i>I</i>', title: 'Курсив (⌘I)' },
  { id: 'strike', label: '<s>S</s>', title: 'Зачёркнутый' },
  { id: 'code', label: '<code>`</code>', title: 'Код в строке' },
  { id: 'link', label: '⛓', title: 'Ссылка (⌘K)' },
  { id: 'quote', label: '❝', title: 'Цитата' },
  { id: 'ul', label: '•≡', title: 'Маркированный список' },
  { id: 'ol', label: '1≡', title: 'Нумерованный список' },
  { id: 'task', label: '☑', title: 'Список задач' },
  { id: 'codeblock', label: '{ }', title: 'Блок кода' },
  { id: 'table', label: '⊞', title: 'Таблица' },
  { id: 'hr', label: '―', title: 'Разделитель' },
  { id: 'undo', label: '↶', title: 'Отменить (⌘Z)' },
  { id: 'redo', label: '↷', title: 'Повторить (⌘⇧Z)' },
];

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

const ACTIVE = {
  h1: ['heading', { level: 1 }], h2: ['heading', { level: 2 }], h3: ['heading', { level: 3 }],
  p: ['paragraph'], bold: ['bold'], italic: ['italic'], strike: ['strike'], code: ['code'],
  link: ['link'], quote: ['blockquote'], ul: ['bulletList'], ol: ['orderedList'],
  task: ['taskList'], codeblock: ['codeBlock'],
};

function renderTools() {
  const grid = $('tools');
  if (!grid.childElementCount) {
    for (const t of TOOLS) {
      const b = document.createElement('button');
      b.className = 'tool';
      b.dataset.tool = t.id;
      b.title = t.title;
      b.innerHTML = t.label;
      b.addEventListener('mousedown', (e) => e.preventDefault());
      b.addEventListener('click', () => runTool(t.id));
      grid.append(b);
    }
  }
  const disabled = !state.current || state.mode === 'read';
  grid.classList.toggle('disabled', disabled);
  grid.querySelectorAll('button').forEach((b) => (b.disabled = disabled));
  updateToolStates();
}

function updateToolStates() {
  const wy = state.mode === 'wysiwyg' && state.current;
  $('tools').querySelectorAll('button').forEach((b) => {
    const a = ACTIVE[b.dataset.tool];
    b.classList.toggle('active', !!(wy && a && editor.isActive(...a)));
  });
}

function runTool(id) {
  if (!state.current || state.mode === 'read') return;
  if (state.mode === 'wysiwyg') {
    if (id === 'link') return wysiwygLink();
    WY[id](editor.chain().focus()).run();
    return;
  }
  sourceTool(id);
}

function wysiwygLink() {
  const prev = editor.getAttributes('link').href ?? 'https://';
  const href = prompt('Адрес ссылки (пусто — убрать ссылку):', prev);
  if (href === null) return;
  const chain = editor.chain().focus().extendMarkRange('link');
  if (!href.trim()) chain.unsetLink().run();
  else if (editor.state.selection.empty && !editor.isActive('link')) {
    chain.insertContent({ type: 'text', text: href, marks: [{ type: 'link', attrs: { href } }] }).run();
  } else chain.setLink({ href }).run();
}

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
      const m = line.text.match(BLOCK_PREFIX);
      const had = m?.[0] ?? '';
      const insert = had.trimEnd() === prefix.trimEnd() ? '' : prefix;
      changes.push({ from: line.from, to: line.from + had.length, insert });
    }
  }
  cm.dispatch({ changes });
  cm.focus();
}

function cmInsertBlock(text) {
  const s = cm.state;
  const line = s.doc.lineAt(s.selection.main.head);
  const pre = line.text.trim() ? '\n\n' : '';
  const pos = line.text.trim() ? line.to : line.from;
  cm.dispatch({ changes: { from: pos, insert: pre + text + '\n' }, selection: { anchor: pos + pre.length + text.length + 1 } });
  cm.focus();
}

function sourceTool(id) {
  switch (id) {
    case 'h1': return cmLinePrefix('# ');
    case 'h2': return cmLinePrefix('## ');
    case 'h3': return cmLinePrefix('### ');
    case 'p': return cmLinePrefix('');
    case 'bold': return cmWrap('**');
    case 'italic': return cmWrap('*');
    case 'strike': return cmWrap('~~');
    case 'code': return cmWrap('`', '`', 'код');
    case 'link': return cmWrap('[', '](https://)', 'ссылка');
    case 'quote': return cmLinePrefix('> ');
    case 'ul': return cmLinePrefix('- ');
    case 'ol': return cmLinePrefix('1. ');
    case 'task': return cmLinePrefix('- [ ] ');
    case 'codeblock': return cmWrap('```\n', '\n```', 'код');
    case 'table': return cmInsertBlock('| Колонка 1 | Колонка 2 | Колонка 3 |\n| --- | --- | --- |\n|  |  |  |\n|  |  |  |');
    case 'hr': return cmInsertBlock('---');
    case 'undo': return cmUndo(cm);
    case 'redo': return cmRedo(cm);
  }
}

// ---------- Table of contents ----------

let tocItems = []; // { level, text, el?, line? }

function collectHeadings() {
  if (state.mode === 'source') {
    const items = [];
    let fence = null;
    for (let n = 1; n <= cm.state.doc.lines; n++) {
      const text = cm.state.doc.line(n).text;
      const f = text.match(/^\s{0,3}(`{3,}|~{3,})/);
      if (f) {
        if (!fence) fence = f[1][0];
        else if (f[1][0] === fence) fence = null;
        continue;
      }
      if (fence) continue;
      const m = text.match(/^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$/);
      if (m) items.push({ level: m[1].length, text: m[2].replace(/[*_`~]/g, ''), line: n });
    }
    return items;
  }
  return headingEls().map((el) => ({
    level: +el.tagName[1], text: el.textContent.trim() || 'Без названия',
  }));
}

function renderToc() {
  const nav = $('toc');
  nav.innerHTML = '';
  tocItems = state.current ? collectHeadings() : [];
  if (!tocItems.length) {
    nav.innerHTML = `<div class="muted">${state.current ? 'В документе нет заголовков' : '—'}</div>`;
    return;
  }
  const min = Math.min(...tocItems.map((i) => i.level));
  tocItems.forEach((item, i) => {
    const a = document.createElement('a');
    a.className = 'toc-item';
    a.style.paddingLeft = 8 + (item.level - min) * 12 + 'px';
    a.textContent = item.text;
    a.dataset.index = i;
    a.addEventListener('click', () => gotoHeading(i));
    nav.append(a);
  });
  highlightActiveToc();
}

// Tiptap re-renders heading DOM nodes, so elements are looked up again on click.
const headingEls = () => [...$('wysiwyg').querySelectorAll('h1,h2,h3,h4,h5,h6')];

function gotoHeading(index) {
  const item = tocItems[index];
  if (!item) return;
  if (item.line) {
    const pos = cm.state.doc.line(item.line).from;
    cm.dispatch({ selection: { anchor: pos }, effects: EditorView.scrollIntoView(pos, { y: 'start', yMargin: 16 }) });
    cm.focus();
  } else {
    const el = headingEls()[index];
    if (el) $('editorScroll').scrollTop = el.offsetTop - 24;
  }
  setActiveToc(index);
}

function setActiveToc(index) {
  $('toc').querySelectorAll('.toc-item').forEach((a) => a.classList.toggle('active', +a.dataset.index === index));
}

function highlightActiveToc() {
  if (!tocItems.length) return;
  let active = 0;
  if (state.mode === 'source') {
    const top = cm.lineBlockAtHeight(cm.scrollDOM.scrollTop + 8);
    const line = cm.state.doc.lineAt(top.from).number;
    tocItems.forEach((it, i) => { if (it.line <= line) active = i; });
  } else {
    const y = $('editorScroll').scrollTop + 60;
    headingEls().forEach((el, i) => { if (el.offsetTop <= y) active = i; });
  }
  setActiveToc(active);
}

$('editorScroll').addEventListener('scroll', () => highlightActiveToc(), { passive: true });

// ---------- Status bar ----------

function renderStatus() {
  const el = $('status');
  if (!state.current) { el.textContent = ''; return; }
  const text = state.markdown;
  const words = (text.match(/[\p{L}\p{N}]+/gu) || []).length;
  const minutes = Math.max(1, Math.round(words / 200));
  const modeName = { read: 'Чтение', wysiwyg: 'Редактор', source: 'Markdown' }[state.mode];
  el.innerHTML = '';
  for (const s of [`${words} слов`, `${text.length} символов`, `≈ ${minutes} мин чтения`, modeName,
    state.current.project.kind === 'upload' ? 'только чтение — сохранение скачает копию' : 'UTF-8 · Markdown']) {
    el.append(Object.assign(document.createElement('span'), { textContent: s }));
  }
}

// ---------- Misc UI ----------

let toastTimer = 0;
function toast(msg) {
  const t = $('toast');
  t.textContent = msg;
  t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (t.hidden = true), 2600);
}

function applyTheme() {
  document.documentElement.dataset.theme = state.theme;
  cm.dispatch({ effects: cmTheme.reconfigure(state.theme === 'dark' ? oneDark : []) });
}

$('themeBtn').addEventListener('click', () => {
  state.theme = state.theme === 'dark' ? 'light' : 'dark';
  localStorage.setItem('sinmd-theme', state.theme);
  applyTheme();
});
$('toggleLeft').addEventListener('click', () => document.body.classList.toggle('hide-left'));
$('toggleRight').addEventListener('click', () => document.body.classList.toggle('hide-right'));
$('saveBtn').addEventListener('click', save);
$('openFolderBtn').addEventListener('click', openFolder);
$('emptyOpen').addEventListener('click', openFolder);
$('newFileBtn').addEventListener('click', newFile);
document.querySelectorAll('.modes button').forEach((b) => b.addEventListener('click', () => setMode(b.dataset.mode)));

$('dirInput').addEventListener('change', (e) => {
  const files = [...e.target.files];
  e.target.value = '';
  if (files.length) addProject(projectFromFiles(files));
});

$('wysiwyg').addEventListener('click', (e) => {
  const a = e.target.closest('a[href]');
  if (a && (state.mode === 'read' || e.metaKey || e.ctrlKey)) {
    e.preventDefault();
    window.open(a.href, '_blank', 'noopener');
  }
});

window.addEventListener('keydown', (e) => {
  const mod = e.metaKey || e.ctrlKey;
  if (!mod) return;
  const k = e.key.toLowerCase();
  if (k === 's') { e.preventDefault(); save(); }
  else if (k === '1' || k === '2' || k === '3') { e.preventDefault(); setMode(['read', 'wysiwyg', 'source'][+k - 1]); }
  else if (k === 'k' && state.mode !== 'read') { e.preventDefault(); runTool('link'); }
  else if (k === 'o') { e.preventDefault(); openFolder(); }
  else if (e.shiftKey && k === 'l') { e.preventDefault(); document.body.classList.toggle('hide-left'); }
  else if (e.shiftKey && k === 'r') { e.preventDefault(); document.body.classList.toggle('hide-right'); }
});

window.addEventListener('beforeunload', (e) => {
  if (syncTimer) syncFromWysiwyg();
  if (isDirty()) e.preventDefault();
});

window.addEventListener('dragover', (e) => { e.preventDefault(); document.body.classList.add('dragging'); });
window.addEventListener('dragleave', (e) => { if (!e.relatedTarget) document.body.classList.remove('dragging'); });
window.addEventListener('drop', (e) => {
  e.preventDefault();
  document.body.classList.remove('dragging');
  const files = [...e.dataTransfer.files].filter((f) => /\.(md|markdown|mdown|txt)$/i.test(f.name));
  if (!files.length) return toast('Перетащите файлы .md');
  addProject(projectFromFiles(files));
});

// ---------- Start ----------

applyTheme();
const demo = loadDemoProject();
state.projects.push(demo);
state.expanded.add('demo:docs');
renderProjects();
applyView();
renderToc();
let last = null;
try { last = JSON.parse(localStorage.getItem('sinmd-last')); } catch {}
const start = (last?.project === 'demo' && findNode(demo.root, last.path)) || findFirstFile(demo.root);
if (start) openFile(demo, start);

if (import.meta.env.DEV) window.__sinmd = { state, editor, cm, setMode };
