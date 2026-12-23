// Coordinates are in CSS pixels at the export view's fixed width.
// Break only in whitespace. Quotes, code blocks and short tables travel together,
// long blocks can wrap between their text lines or table rows.
export async function pageLayout(height) {
  const paper=document.querySelector('#paper')
  document.documentElement.dataset.export='pdf'
  await document.fonts.ready
  scrollTo(0,0)
  const ranges=[]
  function keep(a,b){
    if(b>a && b-a<height-2)ranges.push([Math.floor(a),Math.ceil(b)])
  }
  const atomic='img, .diagram, .equation, .katex, pre, figure, tr, blockquote, .table-wrap, li, h1,h2,h3,h4,h5,h6'
  for(const element of paper.querySelectorAll(atomic)){
    const block=element.getBoundingClientRect()
    keep(block.top,block.bottom)
    if(/^H[1-6]$/.test(element.tagName) && element.nextElementSibling){
      const next=element.nextElementSibling.getBoundingClientRect()
      keep(block.top,Math.min(next.bottom,next.top+38))
    }
  }
  const walker=document.createTreeWalker(paper,NodeFilter.SHOW_TEXT)
  const r=document.createRange()
  while(walker.nextNode()){
    const n=walker.currentNode
    if(!n.textContent.trim()||n.parentElement.closest('svg,.katex,style'))continue
    r.selectNodeContents(n)
    for(const rect of r.getClientRects())keep(rect.top-1,rect.bottom+1)
  }
  ranges.sort((a,b)=>a[0]-b[0] || b[1]-a[1])
  const lines=[]
  for(const next of ranges){
    const last=lines.at(-1)
    if(last && next[0]<last[1] && next[1]-last[0]<height-1)last[1]=Math.max(last[1],next[1])
    else lines.push(next)
  }
  const total=Math.ceil(paper.getBoundingClientRect().bottom)
  const pages=[]
  let y=0, index=0
  do {
    const limit=Math.min(total,y+height)
    let cut=limit
    while(index<lines.length && lines[index][1]<=limit)index++
    if(index<lines.length && lines[index][0]<limit && lines[index][0]>y && limit<total)cut=lines[index][0]
    if(cut<=y)cut=y+height
    pages.push([y,Math.max(1,cut-y)])
    y=cut
  }while(y<total && pages.length<=1200)
  return {pages,total,width:document.documentElement.scrollWidth}
}
