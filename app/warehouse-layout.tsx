'use client';
import {useState} from 'react';
import {Minus,Plus,RotateCcw} from 'lucide-react';

type RackId='K1'|'K2'|'K3'|'K4';
type Slot={code:string;label:string};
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
  {id:'K2',slots:makeSlots('K2',Array(12).fill('THUNG GIAY'))},
  {id:'K3',slots:makeSlots('K3',Array(12).fill('THUNG GIAY'))},
  {id:'K4',slots:makeSlots('K4',Array(24).fill('THUNG GIAY'))}
];

export default function WarehouseLayout(){
  const [zoom,setZoom]=useState(2.4);
  const [rack,setRack]=useState<RackId>('K1');
  const [selected,setSelected]=useState('K1-01');
  const [search,setSearch]=useState('');
  const currentRack=racks.find(item=>item.id===rack)!;
  const visibleSlots=currentRack.slots.filter(slot=>(slot.code+' '+slot.label).toLocaleLowerCase('vi').includes(search.trim().toLocaleLowerCase('vi')));
  const selectedSlot=currentRack.slots.find(slot=>slot.code===selected);
  return <section className="warehouse-layout">
    <section className="warehouse-map-card">
      <div className="warehouse-map-heading">
        <div><b>Layout kho 1</b><small>KHO1_LAYOUT.xlsx · LAYOUT_2D</small></div>
        <div className="warehouse-map-controls">
          <button type="button" aria-label="Thu nhỏ sơ đồ" title="Thu nhỏ" disabled={zoom<=1} onClick={()=>setZoom(value=>Math.max(1,Number((value-.25).toFixed(2))))}><Minus size={16}/></button>
          <span>{Math.round(zoom*100)}%</span>
          <button type="button" aria-label="Phóng to sơ đồ" title="Phóng to" disabled={zoom>=4} onClick={()=>setZoom(value=>Math.min(4,Number((value+.25).toFixed(2))))}><Plus size={16}/></button>
          <button type="button" aria-label="Vừa khung" title="Vừa khung" onClick={()=>setZoom(1)}><RotateCcw size={15}/></button>
        </div>
      </div>
      <div className="warehouse-map-viewport" role="region" aria-label="Sơ đồ kho, kéo để xem các khu vực">
        <img className="warehouse-map-image" src="/kho1-layout.webp" alt="Layout kho 1 nguyên bản từ bảng tính KHO1_LAYOUT" draggable={false} style={{width:(zoom*100)+'%'}}/>
      </div>
      <small className="warehouse-map-hint">Dùng nút + / − để phóng to, kéo ngang để xem toàn bộ mặt bằng.</small>
    </section>

    <section className="warehouse-locations">
      <div className="warehouse-section-title"><h2>Tra cứu vị trí</h2><small>Chỉ xem</small></div>
      <div className="warehouse-rack-tabs">
        {racks.map(item=><button type="button" key={item.id} className={rack===item.id?'active':''} aria-pressed={rack===item.id} onClick={()=>{setRack(item.id);setSelected(item.slots[0].code);setSearch('')}}>
          <b>{item.id}</b><small>{item.slots.length} khoang</small>
        </button>)}
      </div>
      <input className="warehouse-search" placeholder={'Tìm vị trí trong '+rack+'...'} value={search} onChange={event=>setSearch(event.target.value)}/>
      <div className="warehouse-slot-grid">
        {visibleSlots.map(slot=><button type="button" key={slot.code} className={selected===slot.code?'active':''} aria-pressed={selected===slot.code} onClick={()=>setSelected(slot.code)}>
          <b>{slot.code}</b><small>{slot.label}</small>
        </button>)}
        {visibleSlots.length===0&&<p className="warehouse-no-results">Không tìm thấy vị trí.</p>}
      </div>
      {selectedSlot&&<article className="warehouse-location-detail">
        <div className="row"><div><small>VỊ TRÍ ĐANG CHỌN</small><h3>{selectedSlot.code}</h3></div><span className="warehouse-tier-pill">3 tầng</span></div>
        <p>Nhãn ghi trong layout: <b>{selectedSlot.label}</b></p>
      </article>}
      <p className="warehouse-readonly-note">Sơ đồ và nhãn vị trí được lấy từ file Excel. File hiện chưa có mã SKU và số lượng tồn theo từng khoang, nên màn hình này chỉ tra cứu bố trí vị trí; không tự gán hàng vào kệ và không thay đổi dữ liệu tồn kho.</p>
    </section>
  </section>;
}
