// WebKit draws its insertion point at the full paragraph line height.
// Follow the native selection with a font-sized indicator outside the article.
// Leave selection, hit testing, marked text and the IME anchor to WebKit.
export function readingCaret(article){
  const bar=document.createElement('span')
  bar.className='reading-caret'
  bar.setAttribute('aria-hidden','true')
  bar.hidden=true
  document.body.append(bar)
  let pending=0,reveal=false

  function hide(){
    bar.hidden=true
    document.documentElement.removeAttribute('data-caret')
  }
  function position(){
    pending=0
    const follow=reveal
    reveal=false
    const el=document.activeElement,s=getSelection()
    if(!document.hasFocus() || !el?.isContentEditable || !article.contains(el) ||
       !s.rangeCount || !s.isCollapsed || !el.contains(s.focusNode))return hide()
    const range=s.getRangeAt(0)
    let rect=range.getBoundingClientRect()
    if(!rect.height)rect=el.querySelector('br')?.getBoundingClientRect()??el.getBoundingClientRect()
    if(!rect?.height)return hide()
    const clip=el.closest('.table-wrap,pre')?.getBoundingClientRect()
    if(clip && (rect.left<clip.left || rect.left>clip.right))return hide()
    const size=getComputedStyle(el).fontSize
    const x=Math.round(rect.left+scrollX)+'px'
    const y=Math.round(rect.top+rect.height/2+scrollY)+'px'
    if(bar.hidden || bar.style.left!==x || bar.style.top!==y || bar.style.fontSize!==size){
      Object.assign(bar.style,{left:x,top:y,fontSize:size})
      bar.hidden=false
      document.documentElement.setAttribute('data-caret','')
      for(const animation of bar.getAnimations())animation.currentTime=0
    }
    if(follow && (rect.bottom>innerHeight || rect.top<0)){
      window.scrollBy(0,rect.top<0?rect.top-rect.height:rect.bottom-innerHeight+rect.height)
    }
  }
  function refresh(){
    if(!pending)pending=requestAnimationFrame(position)
  }
  function afterInput(){reveal=true;refresh()}
  document.addEventListener('selectionchange',refresh)
  article.addEventListener('focusin',refresh)
  article.addEventListener('focusout',hide)
  article.addEventListener('input',afterInput)
  article.addEventListener('scroll',refresh,true)
  window.addEventListener('resize',refresh)
  window.addEventListener('blur',hide)
  window.addEventListener('focus',refresh)
  new ResizeObserver(refresh).observe(article)
  return {hide,afterInput}
}
