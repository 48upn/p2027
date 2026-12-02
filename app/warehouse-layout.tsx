'use client';
import {useCallback,useDeferredValue,useEffect,useMemo,useState} from 'react';
import {Plus,Trash2,X,Save,Search,MapPin} from 'lucide-react';
type RackId='K1'|'K2'|'K3'|'K4';
type Product={id:string;code:string;name:string;archived_at?:string|null};
type Pallet={id:string;location_code:string;label:string;sort_order:number;items:{id:string;product_id:string;sort_order:number}[]};
type DraftPallet={key:string;label:string;productIds:string[]};
type Slot={code:string;label:string};
const norm=(s:string)=>s.toLocaleLowerCase('vi').normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/đ/g,'d');
const matches=(label:string,q:string)=>norm(q).trim().split(/\s+/).filter(Boolean).every(w=>norm(label).includes(w));
const makeSlots=(rack:RackId,labels:string[]):Slot[]=>labels.map((label,index)=>({code:rack+'-'+String(index+1).padStart(2,'0'),label}));
const k1Labels=[
 ...Array(2).fill('Garnet'),'Metro','Treasury',...Array(3).fill('Glory M'),
 'VÂN DA XANH','KHAY VÀNG','KHAY ĐỎ',...Array(2).fill('Scarlet M'),
 ...Array(2).fill('Harmony M'),...Array(3).fill('Majestic M'),
 ...Array(5).fill('Delightful M'),...Array(4).fill('GRAND VIỆT'),
 ...Array(4).fill('Bliss M'),...Array(2).fill('Delightful M AD'),
 ...Array(6).fill('KHAY ĐỊNH VỊ'),...Array(6).fill('HỘP ĐƠN HÀNG'),
 ...Array(6).fill('HỘP CŨ')
];
const racks:{id:RackId;slots:Slot[]}[]=[
 {id:'K1',slots:makeSlots('K1',k1Labels)},
 {id:'K2',slots:makeSlots('K2',Array(12).fill('THÙNG GIẤY'))},
 {id:'K3',slots:makeSlots('K3',Array(12).fill('THÙNG GIẤY'))},
 {id:'K4',slots:makeSlots('K4',Array(24).fill('THÙNG GIẤY'))}
];
export default function WarehouseLayout({products}:{products:Product[]}){
 const [pallets,setPallets]=useState<Pallet[]>([]);
 const [revision,setRevision]=useState('1');
 const [rack,setRack]=useState<RackId>('K1');
 const [search,setSearch]=useState('');
 const [editing,setEditing]=useState<{location_code:string;bay:string;areaLabel:string;tier:number}|null>(null);
 const [draftPallets,setDraftPallets]=useState<DraftPallet[]>([]);
 const [skuSearch,setSkuSearch]=useState<Record<string,string>>({});
 const [loading,setLoading]=useState(true);
 const [loaded,setLoaded]=useState(false);
 const [busy,setBusy]=useState(false);
 const [online,setOnline]=useState(true);
 const [error,setError]=useState('');
 const [notice,setNotice]=useState('');
 const deferredSearch=useDeferredValue(search);
 const deferredSkuSearch=useDeferredValue(skuSearch);
 const productById=useMemo(()=>new Map(products.map(p=>[p.id,p])),[products]);
 const activeProducts=useMemo(()=>products.filter(p=>!p.archived_at).sort((a,b)=>a.code.localeCompare(b.code,'vi')),[products]);
 const productIndex=useMemo(()=>activeProducts.map(product=>({product,key:norm(product.code+' '+product.name)})),[activeProducts]);
 const palletsByLocation=useMemo(()=>{
  const map=new Map<string,Pallet[]>();
  for(const pallet of pallets){const rows=map.get(pallet.location_code)||[];rows.push(pallet);map.set(pallet.location_code,rows);}
  for(const rows of map.values())rows.sort((a,b)=>a.sort_order-b.sort_order);
  return map;
 },[pallets]);
 const currentRack=racks.find(x=>x.id===rack)!;
 const visibleSlots=useMemo(()=>{
  const q=norm(deferredSearch).trim();
  if(!q)return currentRack.slots;
  return currentRack.slots.filter(slot=>{
   const text=[slot.code,slot.label,...[1,2,3].flatMap(tier=>{
    const code=slot.code+'-T'+tier;
    return (palletsByLocation.get(code)||[]).flatMap(p=>[p.label,...p.items.flatMap(item=>{
     const product=productById.get(item.product_id);
     return product?[product.code,product.name]:[];
    })]);
   })].join(' ');
   return matches(text,q);
  });
 },[currentRack,deferredSearch,palletsByLocation,productById]);
 const loadLayout=useCallback(async()=>{
  setLoading(true);setError('');
  try{
   const response=await fetch('/api/warehouse-layout',{cache:'no-store',signal:AbortSignal.timeout(15000)});
   const body=await response.json();
   if(!response.ok)throw new Error(body.error||'Không tải được vị trí kho');
   setPallets(Array.isArray(body.pallets)?body.pallets:[]);
   setRevision(String(body.revision||'1'));
   setLoaded(true);
  }catch(e){setLoaded(false);setError(e instanceof Error?e.message:'Không tải được vị trí kho');}
  finally{setLoading(false);}
 },[]);
 useEffect(()=>{void loadLayout();},[loadLayout]);
 useEffect(()=>{
  const onlineHandler=()=>setOnline(true),offlineHandler=()=>setOnline(false);
  setOnline(navigator.onLine);
  window.addEventListener('online',onlineHandler);window.addEventListener('offline',offlineHandler);
  return()=>{window.removeEventListener('online',onlineHandler);window.removeEventListener('offline',offlineHandler)};
 },[]);
 function openCell(slot:Slot,tier:number){
  const location_code=slot.code+'-T'+tier;
  const current=palletsByLocation.get(location_code)||[];
  setDraftPallets(current.map(p=>({key:p.id,label:p.label,productIds:p.items.map(i=>i.product_id)})));
  setEditing({location_code,bay:slot.code,areaLabel:slot.label,tier});
  setSkuSearch({});setError('');setNotice('');
 }
 function updatePallet(key:string,patch:Partial<DraftPallet>){setDraftPallets(rows=>rows.map(p=>p.key===key?{...p,...patch}:p));}
 function addPallet(){
  let n=1;while(draftPallets.some(p=>p.label==='P'+n))n++;
  setDraftPallets(rows=>[...rows,{key:crypto.randomUUID(),label:'P'+n,productIds:[]}]);
 }
 function addProduct(key:string,id:string){
  setDraftPallets(rows=>rows.map(p=>p.key===key&&!p.productIds.includes(id)?{...p,productIds:[...p.productIds,id]}:p));
  setSkuSearch(rows=>({...rows,[key]:''}));
 }
 function removeProduct(key:string,id:string){setDraftPallets(rows=>rows.map(p=>p.key===key?{...p,productIds:p.productIds.filter(x=>x!==id)}:p));}
 async function saveCell(){
  if(!editing)return;
  setBusy(true);setError('');
  try{
   if(draftPallets.length>50)throw new Error('Một ô tối đa 50 pallet');
   if(draftPallets.some(p=>!p.label.trim()))throw new Error('Tên pallet không được để trống');
   if(draftPallets.some(p=>p.label.trim().length>40))throw new Error('Tên pallet tối đa 40 ký tự');
   if(draftPallets.some(p=>p.productIds.length===0))throw new Error('Mỗi pallet cần ít nhất một mã hàng');
   if(draftPallets.some(p=>p.productIds.length>50))throw new Error('Mỗi pallet tối đa 50 mã hàng');
   const payload={action:'save',data:{expected_revision:revision,location_code:editing.location_code,pallets:draftPallets.map(p=>({label:p.label.trim(),items:p.productIds.map(product_id=>({product_id}))}))}};
   const response=await fetch('/api/warehouse-layout',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(payload),cache:'no-store'});
   const body=await response.json();
   if(!response.ok)throw new Error(body.error||'Không thể lưu vị trí kho');
   setPallets(Array.isArray(body.pallets)?body.pallets:[]);
   setRevision(String(body.revision||revision));
   setEditing(null);setNotice('Đã lưu vị trí. Tồn kho không thay đổi.');
  }catch(e){setError(e instanceof Error?e.message:'Không thể lưu vị trí kho');}
  finally{setBusy(false);}
 }
 return <section className="warehouse-layout">
  <div className="warehouse-info"><div className="warehouse-info-icon"><MapPin size={18}/></div><div><b>Vị trí kho</b><small>98 khoang · 294 ô lưu trữ · 3 tầng mỗi khoang</small></div></div>
  <p className="warehouse-note">Chạm vào từng ô để thêm nhiều pallet và gán nhiều mã hàng. Không có cột số lượng; dữ liệu vị trí không làm thay đổi tồn kho.</p>
  <div className="warehouse-rack-tabs" role="group" aria-label="Chọn kệ">
   {racks.map(item=><button type="button" key={item.id} className={rack===item.id?'active':''} aria-pressed={rack===item.id} onClick={()=>{setRack(item.id);setSearch('');}}><b>{item.id}</b><small>{item.slots.length} khoang</small></button>)}
  </div>
  <div className="warehouse-searchbar"><Search size={17}/><input type="search" placeholder="Tìm vị trí, mã hàng hoặc tên..." value={search} onChange={e=>setSearch(e.target.value)}/>{search&&<button type="button" aria-label="Xóa tìm kiếm" onClick={()=>setSearch('')}><X size={16}/></button>}</div>
  {notice&&<p className="warehouse-success">{notice}</p>}
  {error&&!editing&&<div className="error"><p>{error}</p><button type="button" onClick={()=>void loadLayout()}>Thử tải lại</button></div>}
  {loading?<div className="warehouse-loading">Đang tải vị trí kho…</div>:<div className="warehouse-sheet">
   <div className="warehouse-sheet-head"><span>Khoang</span><span>Tầng 3</span><span>Tầng 2</span><span>Tầng 1</span></div>
   {visibleSlots.map(slot=><div className="warehouse-grid-row" key={slot.code}>
    <div className="warehouse-bay-label"><b>{slot.code}</b><small>{slot.label}</small></div>
    {[3,2,1].map(tier=>{
     const location_code=slot.code+'-T'+tier,cellPallets=palletsByLocation.get(location_code)||[];
     const codeSet=new Set(cellPallets.flatMap(p=>p.items.map(i=>i.product_id)));
     const previews=Array.from(codeSet).map(id=>productById.get(id)?.code||'').filter(Boolean).slice(0,2);
     return <button type="button" key={location_code} className={'warehouse-cell'+(cellPallets.length?' warehouse-cell-filled':'')} disabled={loading||!loaded} onClick={()=>openCell(slot,tier)}>
      <span className="warehouse-cell-tier">T{tier}</span><b>{cellPallets.length?cellPallets.length+' pallet':'Trống'}</b><small>{codeSet.size} mã hàng</small>
      {previews.length>0&&<span className="warehouse-cell-preview">{previews.join(' · ')}{codeSet.size>2?' …':''}</span>}
     </button>;
    })}
   </div>)}
   {visibleSlots.length===0&&<p className="warehouse-empty">Không tìm thấy vị trí phù hợp.</p>}
  </div>}
  {editing&&<div className="warehouse-edit-overlay" onClick={()=>!busy&&setEditing(null)}>
   <section className="warehouse-edit-panel" role="dialog" aria-modal="true" aria-label={'Chỉnh sửa '+editing.location_code} onClick={e=>e.stopPropagation()}>
    <div className="warehouse-edit-heading"><div><small>VỊ TRÍ ĐANG CHỈNH SỬA</small><h2>{editing.location_code}</h2><span>{editing.areaLabel} · Tầng {editing.tier}</span></div><button type="button" aria-label="Đóng" disabled={busy} onClick={()=>setEditing(null)}><X size={20}/></button></div>
    <p className="warehouse-note">Mỗi ô có thể chứa nhiều pallet. Mỗi pallet có thể chứa nhiều mã hàng.</p>
    {draftPallets.map((p,index)=>{
     const term=deferredSkuSearch[p.key]||'',results=term.trim()?productIndex.filter(x=>matches(x.key,term)).slice(0,8):[];
     return <article className="warehouse-pallet-card" key={p.key}>
      <div className="warehouse-pallet-heading"><div><small>PALLET {index+1}</small><input aria-label="Tên pallet" maxLength={40} value={p.label} placeholder="Ví dụ: P1" onChange={e=>updatePallet(p.key,{label:e.target.value})}/></div><button type="button" className="warehouse-remove" aria-label="Xóa pallet" disabled={busy} onClick={()=>setDraftPallets(rows=>rows.filter(x=>x.key!==p.key))}><Trash2 size={17}/></button></div>
      <small className="warehouse-field-label">MÃ HÀNG</small>
      {p.productIds.map(id=>{const product=productById.get(id);return <div className="warehouse-assigned-product" key={id}><span><b>{product?.code||'Mã không tồn tại'}</b><small>{product?.name||id}{product?.archived_at?' · Đã lưu trữ':''}</small></span><button type="button" aria-label="Bỏ mã hàng" disabled={busy} onClick={()=>removeProduct(p.key,id)}><X size={16}/></button></div>;})}
      <div className="warehouse-sku-search"><Search size={16}/><input type="search" placeholder="Tìm mã hoặc tên sản phẩm..." value={skuSearch[p.key]||''} onChange={e=>setSkuSearch(rows=>({...rows,[p.key]:e.target.value}))}/></div>
      {results.length>0&&<div className="warehouse-sku-results">{results.map(({product})=><button type="button" key={product.id} disabled={p.productIds.includes(product.id)||p.productIds.length>=50} onClick={()=>addProduct(p.key,product.id)}><span><b>{product.code}</b><small>{product.name}</small></span><Plus size={16}/></button>)}</div>}
      {term.trim()&&results.length===0&&<small className="warehouse-muted">Không tìm thấy mã hàng.</small>}
     </article>;
    })}
    {draftPallets.length===0&&<p className="warehouse-empty">Ô này chưa có pallet. Nhấn “Thêm pallet” để bắt đầu.</p>}
    <button type="button" className="warehouse-add-pallet full" disabled={busy||draftPallets.length>=50} onClick={addPallet}><Plus size={17}/> Thêm pallet</button>
    {error&&<div className="error"><p>{error}</p><button type="button" disabled={busy} onClick={()=>{setEditing(null);void loadLayout();}}>Tải lại dữ liệu</button></div>}
    <div className="warehouse-edit-actions"><button type="button" disabled={busy} onClick={()=>setEditing(null)}>Hủy</button><button type="button" className="primary" disabled={busy||!online} onClick={()=>void saveCell()}><Save size={17}/>{busy?'Đang lưu…':'Lưu ô'}</button></div>
    {!online&&<small className="warehouse-muted">Cần kết nối mạng để lưu thay đổi.</small>}
   </section>
  </div>}
 </section>;
}
