// Whitespace is part of the writing surface. A click must never change the file,
// allocate an undo step or put placeholder text on the clipboard.
const hint='开始写作，或输入 / 插入内容'
const host='[data-write][contenteditable=true]'
const blank=/^[ \t\n]*$/

export function readingSurface(article,editor){
  const root=document.documentElement
  let press=null
  function refresh(source){
    const open=editor.enabled() && blank.test(source) && !/\n[ \t]*\n/.test(source)
    root.toggleAttribute('data-blank-page',open)
    const first=article.querySelector('p > '+host)
    if(first){
      if(open)first.setAttribute('aria-placeholder',hint)
      else first.removeAttribute('aria-placeholder')
    }
  }
  function mount(source,focusEmpty){
    root.toggleAttribute('data-writable',editor.enabled())
    refresh(source)
    if(focusEmpty && root.hasAttribute('data-blank-page'))focusFirst()
  }
  function focusFirst(){
    const first=article.querySelector(host)
    if(first)editor.focus(first,0)
  }
  function edge(el,forward){
    if(el?.matches('p,h1,h2,h3,h4,h5,h6,li') && editor.focusEdge(el,forward))return true
    const nodes=el?.querySelectorAll(host)
    if(!nodes?.length)return false
    const target=forward?nodes[0]:nodes[nodes.length-1]
    editor.focus(target,forward?0:target.textContent.length)
    return true
  }
  function end(){
    const last=article.lastElementChild
    if(last?.matches('p') && !last.textContent && !last.querySelector('img,a,.missing,code,.katex') && edge(last,true))return
    editor.append()
  }
  document.addEventListener('pointerdown',e=>{
    press=e.button===0 && !e.ctrlKey && !e.metaKey && !e.altKey && !e.shiftKey
      ? {x:e.clientX,y:e.clientY}:null
  },true)
  document.addEventListener('pointercancel',()=>{press=null})
  document.addEventListener('click',e=>{
    const point=press
    press=null
    if(!point || Math.hypot(e.clientX-point.x,e.clientY-point.y)>4 ||
       !editor.enabled() || e.defaultPrevented || !getSelection().isCollapsed)return
    const el=e.target
    if(el.closest('a,button,input,img,.missing,.reading-tools,.code-actions,.block-preview,'+host))return
    const canvas=el===article || el===root || el===document.body
    if(!canvas && !article.contains(el))return
    if(root.hasAttribute('data-blank-page') && canvas)return focusFirst()
    const x=e.clientX,y=e.clientY
    const block=el.closest('td,th,p,li,h1,h2,h3,h4,h5,h6,pre,blockquote')
    if(block && (el===block || el.matches('ul,ol'))){
      const first=block.firstElementChild,last=block.lastElementChild
      if(first && !first.matches(host) && x<=first.getBoundingClientRect().left && edge(block,true))return
      if(last && !last.matches(host) && x>=last.getBoundingClientRect().right && edge(block,false))return
      const nodes=[...block.querySelectorAll(host)]
      if(nodes.length){
        const rect=nodes[0].getBoundingClientRect()
        if(x<=rect.left || y<rect.top)return edge(block,true)
        return edge(block,false)
      }
    }
    if(!canvas)return
    const last=article.lastElementChild
    if(!last || y>=last.getBoundingClientRect().bottom)return end()
    // A click in a side margin or just between paragraphs should land in the
    // closest line, without turning a selection gesture into a second edit.
    let nearest=Infinity,target
    for(const child of article.children){
      const r=child.getBoundingClientRect()
      const distance=Math.max(0,r.top-y,y-r.bottom)
      if(distance<nearest){target=child;nearest=distance}
      if(r.top>y)break
    }
    if(target){
      const r=target.getBoundingClientRect()
      edge(target,y<r.top || y<=r.bottom && x<=r.left)
    }
  })
  return {mount,refresh,end}
}
