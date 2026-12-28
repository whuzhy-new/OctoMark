import {readingIcon} from './ReadingIcons.js'

// Only mount handles for boundaries actually on screen. A document can
// contain a few thousand variable-height rows in a single table.
function visibleEdges(items,vertical,low,high){
  const start=vertical?'top':'left',end=vertical?'bottom':'right'
  let a=0,b=items.length
  while(a<b){
    const mid=(a+b)>>1
    if(items[mid].getBoundingClientRect()[start]<low-.5)a=mid+1
    else b=mid
  }
  const edges=[]
  for(let i=a;i<=items.length;i++){
    const pos=i<items.length?items[i].getBoundingClientRect()[start]:items[i-1].getBoundingClientRect()[end]
    if(pos>high+.5)break
    if(pos>=low-.5)edges.push({index:i,pos})
  }
  return edges
}

export function tableEdges(layer,editor){
  const dots=new Map()
  const tip=document.createElement('div')
  tip.className='table-tip'
  tip.setAttribute('aria-hidden','true')
  tip.hidden=true
  layer.append(tip)
  let active=null,previous
  function clear(){
    if(!active)return
    active.classList.remove('table-between')
    active=null
    tip.hidden=true
    editor.marker(null)
  }
  function hover(button){
    if(button===active || !editor.enabled())return
    clear()
    if(!button)return
    const {axis,index}=button.dataset
    active=button
    button.classList.add('table-between')
    editor.highlight(null)
    editor.marker(axis,+index)
    const r=button.getBoundingClientRect(),cx=r.left+11,cy=r.top+11
    tip.textContent=axis==='row'?'插入行':'插入列'
    tip.hidden=false
    const x=Math.max(5,Math.min(innerWidth-tip.offsetWidth-5,Math.round(cx-tip.offsetWidth/2)))
    const below=cy<tip.offsetHeight+34
    tip.style.left=x+'px'
    tip.style.top=Math.round(below?cy+25:cy-25-tip.offsetHeight)+'px'
    tip.style.setProperty('--arrow-x',Math.max(9,Math.min(tip.offsetWidth-9,cx-x))+'px')
    tip.classList.toggle('below',below)
  }
  function create(axis,index,last){
    const vertical=axis==='row'
    const button=document.createElement('button')
    button.className='table-dot '+axis+'-dot'+(last?' add-'+axis:'')
    button.dataset.axis=axis
    button.dataset.index=index
    button.type='button'
    button.tabIndex=-1
    const target=vertical?'行':'列'
    button.setAttribute('aria-label',last?'在末尾添加'+target:'在第 '+(index+1)+' '+target+'前插入'+target)
    button.append(readingIcon('add'))
    button.onpointerenter=()=>hover(button)
    button.onpointerleave=()=>{if(active===button)clear()}
    button.onclick=()=>{
      if(!editor.enabled())return
      clear()
      editor.insert(axis,index)
    }
    layer.append(button)
    return button
  }
  function layout(table,box,left,top,force){
    const sign=[box.left,box.top,box.width,box.height,table.parentElement.scrollLeft,innerHeight]
    if(!force && previous?.table===table && sign.every((v,i)=>v===previous.sign[i]))return
    previous={table,sign}
    const visible=new Set()
    function draw(axis,items,min,max){
      for(const {index,pos} of visibleEdges(items,axis==='row',min,max)){
        const key=axis+index
        const button=dots.get(key)??create(axis,index,index===items.length)
        dots.set(key,button)
        visible.add(key)
        button.style.left=Math.round((axis==='row'?left:pos)-11)+'px'
        button.style.top=Math.round((axis==='row'?pos:top)-11)+'px'
      }
    }
    draw('row',table.rows,0,innerHeight)
    draw('col',table.rows[0].cells,box.left,box.right)
    for(const [key,button] of dots){
      if(visible.has(key))continue
      if(button===active)clear()
      button.remove()
      dots.delete(key)
    }
  }
  function reset(){
    clear()
    previous=null
    for(const button of dots.values())button.remove()
    dots.clear()
  }
  return {layout,clear,reset,near:(axis,i)=>hover(dots.get(axis+i))}
}
