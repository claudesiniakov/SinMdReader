import { demoFiles } from './sample.js';

const DEMO_KEY = 'sinmd-demo-v1';
export const MD_RE = /\.(md|markdown|mdown|txt)$/i;
const SKIP = new Set(['node_modules', '.git']);

export const supportsFS = typeof window.showDirectoryPicker === 'function';

function sortTree(node) {
  if (!node.children) return;
  node.children.sort((a, b) =>
    a.kind !== b.kind ? (a.kind === 'dir' ? -1 : 1) : a.name.localeCompare(b.name, 'ru'),
  );
  node.children.forEach(sortTree);
}

function treeFromPaths(name, paths) {
  const root = { name, path: '', kind: 'dir', children: [] };
  for (const p of paths) {
    const parts = p.split('/');
    let cur = root;
    parts.forEach((part, i) => {
      const path = parts.slice(0, i + 1).join('/');
      if (i === parts.length - 1) {
        cur.children.push({ name: part, path, kind: 'file' });
        return;
      }
      let d = cur.children.find((c) => c.kind === 'dir' && c.name === part);
      if (!d) {
        d = { name: part, path, kind: 'dir', children: [] };
        cur.children.push(d);
      }
      cur = d;
    });
  }
  sortTree(root);
  return root;
}

export function findNode(node, path) {
  if (node.path === path) return node;
  for (const c of node.children ?? []) {
    const f = findNode(c, path);
    if (f) return f;
  }
  return null;
}

export function loadDemoProject() {
  let files = null;
  try {
    files = JSON.parse(localStorage.getItem(DEMO_KEY));
  } catch {}
  if (!files) files = { ...demoFiles };
  const project = { id: 'demo', name: 'Демо-проект', kind: 'demo', files };
  project.root = treeFromPaths(project.name, Object.keys(files));
  return project;
}

export function resetDemo() {
  localStorage.removeItem(DEMO_KEY);
}

async function readDir(handle, path) {
  const node = { name: handle.name, path, kind: 'dir', handle, children: [] };
  for await (const [name, h] of handle.entries()) {
    if (name.startsWith('.') || SKIP.has(name)) continue;
    const p = path ? `${path}/${name}` : name;
    if (h.kind === 'directory') {
      const child = await readDir(h, p);
      if (child.children.length) node.children.push(child);
    } else if (MD_RE.test(name)) {
      node.children.push({ name, path: p, kind: 'file', handle: h });
    }
  }
  sortTree(node);
  return node;
}

export async function pickFolder() {
  const handle = await window.showDirectoryPicker({ mode: 'readwrite' });
  const root = await readDir(handle, '');
  return { id: crypto.randomUUID(), name: handle.name, kind: 'fs', handle, root };
}

// Fallback for browsers without the File System Access API: files are read-only,
// saving downloads a copy.
export function projectFromFiles(fileList, fallbackName = 'Открытые файлы') {
  const files = {};
  let name = fallbackName;
  for (const f of fileList) {
    const rel = f.webkitRelativePath || f.name;
    const parts = rel.split('/');
    if (parts.some((x) => x.startsWith('.') || SKIP.has(x))) continue;
    if (parts.length > 1) name = parts[0];
    const p = parts.length > 1 ? parts.slice(1).join('/') : rel;
    if (MD_RE.test(p)) files[p] = f;
  }
  const project = { id: crypto.randomUUID(), name, kind: 'upload', files };
  project.root = treeFromPaths(name, Object.keys(files));
  return project;
}

export async function readFile(project, node) {
  if (project.kind === 'fs') return (await node.handle.getFile()).text();
  const f = project.files[node.path];
  if (f == null) return '';
  return typeof f === 'string' ? f : f.text();
}

function download(name, content) {
  const url = URL.createObjectURL(new Blob([content], { type: 'text/markdown' }));
  const a = Object.assign(document.createElement('a'), { href: url, download: name });
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

export async function writeFile(project, node, content) {
  if (project.kind === 'fs') {
    if ((await node.handle.queryPermission?.({ mode: 'readwrite' })) !== 'granted') {
      await node.handle.requestPermission?.({ mode: 'readwrite' });
    }
    const w = await node.handle.createWritable();
    await w.write(content);
    await w.close();
    return 'saved';
  }
  project.files[node.path] = content;
  if (project.kind === 'demo') {
    localStorage.setItem(DEMO_KEY, JSON.stringify(project.files));
    return 'saved';
  }
  download(node.name, content);
  return 'downloaded';
}

export async function createFile(project, rawName) {
  let name = rawName.trim().replace(/[\\/:*?"<>|]/g, '-');
  if (!name) return null;
  if (!MD_RE.test(name)) name += '.md';
  const existing = findNode(project.root, name);
  if (existing) return existing;
  const initial = `# ${name.replace(MD_RE, '')}\n\n`;
  if (project.kind === 'fs') {
    const handle = await project.handle.getFileHandle(name, { create: true });
    const node = { name, path: name, kind: 'file', handle };
    const w = await handle.createWritable();
    await w.write(initial);
    await w.close();
    project.root.children.push(node);
    sortTree(project.root);
    return node;
  }
  project.files[name] = initial;
  if (project.kind === 'demo') localStorage.setItem(DEMO_KEY, JSON.stringify(project.files));
  project.root = treeFromPaths(project.name, Object.keys(project.files));
  return findNode(project.root, name);
}
