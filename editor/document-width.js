const defaultWidth = 820;
const minimumWidth = 360;
const maximumWidth = 2000;

export function createDocumentWidthControls({ controls, preview, editor, editorScroll, onChange }) {
  const handles = Array.from(controls.querySelectorAll('button'));
  let preferredWidth = defaultWidth;
  let prose = null;
  let viewport = null;
  let drag = null;

  function alignHandles() {
    controls.hidden = !prose || viewport.clientWidth <= minimumWidth;
    if (controls.hidden) return;
    const { left, width } = prose.getBoundingClientRect();
    controls.style.left = `${left}px`;
    controls.style.width = `${width}px`;
  }

  function showWidth(width) {
    document.documentElement.style.setProperty('--document-width', `${width}px`);
    for (const handle of handles) handle.setAttribute('aria-valuenow', width);
  }

  function setWidth(width) {
    if (!Number.isFinite(width)) return;
    preferredWidth = Math.min(maximumWidth, Math.max(minimumWidth, Math.round(width)));
    showWidth(preferredWidth);
  }

  function commitWidth(width) {
    const previous = preferredWidth;
    setWidth(width);
    if (preferredWidth !== previous) onChange(preferredWidth);
  }

  function limitToViewport(width) {
    return Math.max(minimumWidth, Math.min(maximumWidth, viewport.clientWidth, Math.round(width)));
  }

  function resize(event) {
    if (drag?.pointer !== event.pointerId) return;
    const offset = (event.clientX - drag.startX) * drag.direction;
    drag.width = limitToViewport(drag.startWidth + 2 * offset);
    showWidth(drag.width === drag.startWidth ? preferredWidth : drag.width);
  }

  function finishResize(commit) {
    if (!drag) return;
    const { handle, pointer, startWidth, width } = drag;
    drag = null;
    controls.classList.remove('resizing');
    if (handle.hasPointerCapture(pointer)) handle.releasePointerCapture(pointer);
    if (commit && startWidth !== width) commitWidth(width);
    else showWidth(preferredWidth);
  }

  for (const handle of handles) {
    handle.setAttribute('aria-valuemin', minimumWidth);
    handle.setAttribute('aria-valuemax', maximumWidth);
    handle.setAttribute('aria-valuenow', defaultWidth);
    const direction = handle.dataset.side === 'left' ? -1 : 1;
    handle.addEventListener('pointerdown', (event) => {
      if (event.button !== 0 || drag || controls.hidden) return;
      event.preventDefault();
      const startWidth = Math.round(prose.getBoundingClientRect().width);
      drag = { handle, pointer: event.pointerId, startX: event.clientX, startWidth, width: startWidth, direction };
      handle.setPointerCapture(event.pointerId);
      controls.classList.add('resizing');
    });
    handle.addEventListener('pointermove', resize);
    handle.addEventListener('pointerup', (event) => {
      if (drag?.pointer !== event.pointerId) return;
      resize(event);
      finishResize(true);
    });
    for (const eventName of ['pointercancel', 'lostpointercapture']) {
      handle.addEventListener(eventName, (event) => {
        if (drag?.pointer === event.pointerId) finishResize(false);
      });
    }
    handle.addEventListener('dblclick', () => commitWidth(defaultWidth));
    handle.addEventListener('keydown', (event) => {
      if (controls.hidden) return;
      if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
      event.preventDefault();
      const width = Math.round(prose.getBoundingClientRect().width);
      const step = event.key === 'ArrowLeft' ? -16 : 16;
      const next = limitToViewport(width + step * direction);
      if (next !== width) commitWidth(next);
    });
  }

  document.addEventListener('keydown', (event) => {
    if (drag && event.key === 'Escape') {
      event.preventDefault();
      finishResize(false);
    }
  });
  window.addEventListener('blur', () => finishResize(false));
  document.addEventListener('scroll', alignHandles, true);
  const observer = new ResizeObserver(alignHandles);
  observer.observe(preview);
  observer.observe(editor);

  return {
    setWidth,
    setMode(mode) {
      finishResize(false);
      prose = mode === 'read' ? preview : mode === 'wysiwyg' ? editor : null;
      viewport = mode === 'read' ? document.documentElement : editorScroll;
      alignHandles();
    },
  };
}
