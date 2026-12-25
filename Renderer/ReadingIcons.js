// One 20 point grid keeps symbols legible across the document fonts. The
// strokes use the menu's semantic foreground, including the selected state.
const paths={
  '':'M11 4H8a4 4 0 0 0 0 8h1 M9 5v11 M13 4v12 M8 4h8',
  '- ':'M7 5h10M7 10h10M7 15h10M3 5h.4M3 10h.4M3 15h.4',
  '1. ':'M8 5h9M8 10h9M8 15h9M2.8 4l1.4-1v4M3 7h2.2M2.7 12.5c0-2 3.2-2 2.8 0L3 15h2.7',
  '- [ ] ':'M11 3.5H6a2.5 2.5 0 0 0-2.5 2.5v8A2.5 2.5 0 0 0 6 16.5h8a2.5 2.5 0 0 0 2.5-2.5v-4M7 9.5l3 3 7-8',
  '> ':'M4 4v12M8 5.5h8M8 10h8M8 14.5h5',
  code:'M6 6l-4 4 4 4M14 6l4 4-4 4M11.5 4l-3 12',
  table:'M5 3.5h10a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2ZM3 8h14M3 12.3h14M8 8v8.5',
  rule:'M2.5 10h15',
  image:'M5 3.5h10a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2ZM3 13l4-4 6.5 7M11 12.5l2.5-2.5 3.5 3.5M12 7h.4',
  link:'M8 12l4-4M7 8 5 10a3.5 3.5 0 0 0 5 5l2-2M13 12l2-2a3.5 3.5 0 0 0-5-5l-2 2',
  above:'M10 15V5M5.5 9.5 10 5l4.5 4.5M4 17.5h12',
  below:'M10 5v10M5.5 10.5 10 15l4.5-4.5M4 2.5h12',
  add:'M3.5 10h13M10 3.5v13',
  grip:'M7.5 4.5h.01M12.5 4.5h.01M7.5 10h.01M12.5 10h.01M7.5 15.5h.01M12.5 15.5h.01'
}
export function readingIcon(key,fallback=''){
  const path=paths[key]
  if(!path)return document.createTextNode(fallback)
  const ns='http://www.w3.org/2000/svg'
  const svg=document.createElementNS(ns,'svg')
  svg.setAttribute('viewBox','0 0 20 20')
  svg.setAttribute('aria-hidden','true')
  const p=document.createElementNS(ns,'path')
  p.setAttribute('d',path)
  p.setAttribute('stroke-width',key==='grip'?'2.9':'1.55')
  svg.append(p)
  return svg
}
