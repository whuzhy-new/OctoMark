// Keep selections as disjoint rectangles. A long column is one rectangle
// regardless of its height. Removing one cell splits it into at most two.
export function contains(area,r,c){
  return r>=area.top && r<area.top+area.rows && c>=area.left && c<area.left+area.cols
}

function subtract(area,cut){
  const top=Math.max(area.top,cut.top),left=Math.max(area.left,cut.left)
  const bottom=Math.min(area.top+area.rows,cut.top+cut.rows)
  const right=Math.min(area.left+area.cols,cut.left+cut.cols)
  if(top>=bottom || left>=right)return [area]
  return [
    {top:area.top,left:area.left,rows:top-area.top,cols:area.cols},
    {top:bottom,left:area.left,rows:area.top+area.rows-bottom,cols:area.cols},
    {top,left:area.left,rows:bottom-top,cols:left-area.left},
    {top,left:right,rows:bottom-top,cols:area.left+area.cols-right}
  ].filter(a=>a.rows && a.cols)
}

// Merge aligned neighbours so extending the selection to a complete row,
// column or table restores the same actions as one continuous drag.
function merge(areas,axis,n,cross,size){
  areas.sort((a,b)=>a[cross]-b[cross] || a[size]-b[size] || a[axis]-b[axis])
  const out=[]
  for(const a of areas){
    const prev=out.at(-1)
    if(prev && prev[cross]===a[cross] && prev[size]===a[size] && prev[axis]+prev[n]===a[axis]){
      out[out.length-1]={...prev,[n]:prev[n]+a[n]}
    }else out.push(a)
  }
  return out
}
export function combine(base,box,remove){
  let areas=base.flatMap(a=>subtract(a,box))
  if(!remove)areas.push(box)
  if(areas.length<2)return areas
  // A filled rectangle may consist of a patchwork with no aligned pair.
  // Check total coverage before joining the remaining partial strips.
  let top=Infinity,left=Infinity,bottom=0,right=0,total=0
  for(const a of areas){
    top=Math.min(top,a.top);left=Math.min(left,a.left)
    bottom=Math.max(bottom,a.top+a.rows);right=Math.max(right,a.left+a.cols)
    total+=a.rows*a.cols
  }
  if(total===(bottom-top)*(right-left))return [{top,left,rows:bottom-top,cols:right-left}]
  let before
  do{
    before=areas.length
    areas=merge(areas,'left','cols','top','rows')
    areas=merge(areas,'top','rows','left','cols')
  }while(areas.length<before)
  return areas.sort((a,b)=>a.top-b.top || a.left-b.left)
}

// A row shared by two rectangles must be inserted or deleted only once.
// Spans are returned in reverse order so lower source indices stay valid.
export function spans(areas,axis){
  const pos=axis==='row'?'top':'left',count=axis+'s'
  const result=[]
  for(const a of [...areas].sort((a,b)=>a[pos]-b[pos])){
    const last=result.at(-1)
    if(last && last.at+last.count>=a[pos])last.count=Math.max(last.count,a[pos]+a[count]-last.at)
    else result.push({at:a[pos],count:a[count]})
  }
  return result.reverse()
}
export function indices(areas,axis){
  return spans(areas,axis).reverse().flatMap(({at,count})=>Array.from({length:count},(_,i)=>at+i))
}
