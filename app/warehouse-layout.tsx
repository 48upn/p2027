'use client';
import { useCallback, useDeferredValue, useEffect, useMemo, useState } from 'react';
import { Plus, Trash2, X, Save, Search, MapPin } from 'lucide-react';
type Product = { id: string; code: string; name: string; archived_at?: string | null };
type Pallet = { id: string; location_code: string; label: string; sort_order: number; items: { id: string; product_id: string; sort_order: number }[] };
type DraftPallet = { key: string; label: string; productIds: string[]; slot?: string };
type RackId = 'K1' | 'K2' | 'K3' | 'K4';
type EditingBay = { bay_code: string; title: string };
const norm = (s: string) => s.toLocaleLowerCase('vi').normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/đ/g, 'd');
const matches = (label: string, q: string) => norm(q).trim().split(/\s+/).filter(Boolean).every(w => norm(label).includes(w));
const TIERS = ['T1', 'T2', 'T3'] as const;
const FLOOR_PALLET_LIMIT = 5;
const RACKS: { id: RackId; bayCount: number; headerRow: number; firstTierRow: number }[] = [
    { id: 'K1', bayCount: 50, headerRow: 1, firstTierRow: 2 },
    { id: 'K2', bayCount: 12, headerRow: 11, firstTierRow: 12 },
    { id: 'K3', bayCount: 12, headerRow: 19, firstTierRow: 16 },
    { id: 'K4', bayCount: 24, headerRow: 19, firstTierRow: 16 }
];
const bayCode = (rack: RackId, index: number) => rack + '-' + String(index).padStart(2, '0');
function bayTierInfo(bay: string, tier: typeof TIERS[number]) {
    const [group, bayNumber] = bay.split('-'), index = Number(bayNumber), tierNumber = Number(tier.slice(1));
    const column = group === 'K4' ? index + 15 : index + 1;
    const firstRow = RACKS.find(rack => rack.id === group)?.firstTierRow || 16;
    const row = firstRow + (3 - tierNumber);
    return { location_code: bay + '-' + tier, cell_key: `R${row}C${column}`, defaultLabel: '' };
}
function bayHeaderInfo(bay: string) {
    const [group, bayNumber] = bay.split('-'), index = Number(bayNumber), rack = RACKS.find(item => item.id === group);
    const row = rack?.headerRow || 1, column = group === 'K4' ? index + 15 : index + 1;
    return { cell_key: `R${row}C${column}`, defaultLabel: bay };
}
export default function WarehouseLayout({ products }: { products: Product[] }) {
    const [pallets, setPallets] = useState<Pallet[]>([]);
    const [cellLabels, setCellLabels] = useState<Record<string, string>>({});
    const [revision, setRevision] = useState('1');
    const [rack, setRack] = useState<RackId>('K1');
    const [search, setSearch] = useState('');
    const [editing, setEditing] = useState<EditingBay | null>(null);
    const [draftPallets, setDraftPallets] = useState<DraftPallet[]>([]);
    const [draftTierLabels, setDraftTierLabels] = useState<Record<string, string>>({});
    const [draftBayHeaderLabel, setDraftBayHeaderLabel] = useState('');
    const [skuSearch, setSkuSearch] = useState<Record<string, string>>({});
    const [loading, setLoading] = useState(true);
    const [loaded, setLoaded] = useState(false);
    const [busy, setBusy] = useState(false);
    const [online, setOnline] = useState(true);
    const [error, setError] = useState('');
    const [notice, setNotice] = useState('');
    const deferredSearch = useDeferredValue(search);
    const deferredSkuSearch = useDeferredValue(skuSearch);
    const productById = useMemo(() => new Map(products.map(p => [p.id, p])), [products]);
    const activeProducts = useMemo(() => products.filter(p => !p.archived_at).sort((a, b) => a.code.localeCompare(b.code, 'vi')), [products]);
    const productIndex = useMemo(() => activeProducts.map(product => ({ product, key: norm(product.code + ' ' + product.name) })), [activeProducts]);
    const palletsByLocation = useMemo(() => {
        const map = new Map<string, Pallet[]>();
        for (const pallet of pallets) { const rows = map.get(pallet.location_code) || []; rows.push(pallet); map.set(pallet.location_code, rows); }
        for (const rows of map.values()) rows.sort((a, b) => a.sort_order - b.sort_order);
        return map;
    }, [pallets]);
    const currentRack = RACKS.find(item => item.id === rack)!;
    const visibleBays = useMemo(() => {
        const q = norm(deferredSearch).trim();
        return Array.from({ length: currentRack.bayCount }, (_, index) => bayCode(currentRack.id, index + 1)).filter(bay => {
            const header = cellLabels[bayHeaderInfo(bay).cell_key] || bay;
            const rackLocations = TIERS.flatMap(tier => {
                const info = bayTierInfo(bay, tier);
                const tierLabel = cellLabels[info.cell_key] || '';
                const stored = palletsByLocation.get(info.location_code) || [];
                return [info.location_code, tierLabel, ...stored.flatMap(p => [p.label, ...p.items.flatMap(item => { const product = productById.get(item.product_id); return product ? [product.code, product.name] : [] })])];
            });
            const floor = palletsByLocation.get(bay + '-D') || [];
            const floorDetails = floor.flatMap(p => [p.label, ...p.items.flatMap(item => { const product = productById.get(item.product_id); return product ? [product.code, product.name] : [] })]);
            return !q || matches([bay, header, ...rackLocations, ...floorDetails].join(' '), q);
        });
    }, [currentRack, deferredSearch, palletsByLocation, productById, cellLabels]);
    const loadLayout = useCallback(async () => {
        setLoading(true); setError('');
        try {
            const response = await fetch('/api/warehouse-layout', { cache: 'no-store', signal: AbortSignal.timeout(15000) });
            const body = await response.json();
            if (!response.ok) throw new Error(body.error || 'Không tải được vị trí kho');
            setPallets(Array.isArray(body.pallets) ? body.pallets : []);
            setCellLabels(body.cell_labels && typeof body.cell_labels === 'object' ? body.cell_labels : {});
            setRevision(String(body.revision || '1'));
            setLoaded(true);
        } catch (e) { setLoaded(false); setError(e instanceof Error ? e.message : 'Không tải được vị trí kho'); }
        finally { setLoading(false); }
    }, []);
    useEffect(() => { void loadLayout(); }, [loadLayout]);
    useEffect(() => {
        const onlineHandler = () => setOnline(true), offlineHandler = () => setOnline(false);
        setOnline(navigator.onLine);
        window.addEventListener('online', onlineHandler); window.addEventListener('offline', offlineHandler);
        return () => { window.removeEventListener('online', onlineHandler); window.removeEventListener('offline', offlineHandler) };
    }, []);
    function openBay(bay: string, addFloorPallet = false) {
        const tierLabels: Record<string, string> = {}, draft: DraftPallet[] = [], header = bayHeaderInfo(bay);
        setDraftBayHeaderLabel(cellLabels[header.cell_key] ?? header.defaultLabel);
        for (const tier of TIERS) {
            const info = bayTierInfo(bay, tier);
            tierLabels[tier] = cellLabels[info.cell_key] ?? info.defaultLabel;
            const current = palletsByLocation.get(info.location_code) || [];
            draft.push(...current.map(p => ({ key: p.id, label: p.label, productIds: p.items.map(i => i.product_id), slot: tier })));
        }
        const floor = palletsByLocation.get(bay + '-D') || [];
        draft.push(...floor.map(p => ({ key: p.id, label: p.label, productIds: p.items.map(i => i.product_id), slot: 'D' })));
        if (addFloorPallet && floor.length < FLOOR_PALLET_LIMIT) {
            let n = 1; while (draft.some(p => p.label === 'P' + n)) n++;
            draft.push({ key: crypto.randomUUID(), label: 'P' + n, productIds: [], slot: 'D' });
        }
        setDraftPallets(draft); setDraftTierLabels(tierLabels);
        setEditing({ title: bay, bay_code: bay });
        setSkuSearch({}); setError(''); setNotice('');
    }
    function updatePallet(key: string, patch: Partial<DraftPallet>) { setDraftPallets(rows => rows.map(p => p.key === key ? { ...p, ...patch } : p)); }
    function addPallet(slot?: string) {
        if (slot === 'D' && draftPallets.filter(p => p.slot === 'D').length >= FLOOR_PALLET_LIMIT) return;
        if (slot && slot !== 'D' && draftPallets.some(p => p.slot === slot)) return;
        let n = 1; while (draftPallets.some(p => p.label === 'P' + n)) n++;
        setDraftPallets(rows => [...rows, { key: crypto.randomUUID(), label: 'P' + n, productIds: [], slot }]);
    }
    function addProduct(key: string, id: string) {
        setDraftPallets(rows => rows.map(p => p.key === key && !p.productIds.includes(id) && (p.slot === 'D' || p.productIds.length === 0) ? { ...p, productIds: [...p.productIds, id] } : p));
        setSkuSearch(rows => ({ ...rows, [key]: '' }));
    }
    function removeProduct(key: string, id: string) { setDraftPallets(rows => rows.map(p => p.key === key ? { ...p, productIds: p.productIds.filter(x => x !== id) } : p)); }
    async function saveBay() {
        if (!editing) return;
        setBusy(true); setError('');
        try {
            if (draftPallets.filter(p => p.slot === 'D').length > FLOOR_PALLET_LIMIT) throw new Error('Mỗi bay tối đa 5 pallet ngoài đất');
            if (TIERS.some(tier => draftPallets.filter(p => p.slot === tier).length > 1)) throw new Error('Mỗi tầng kệ chỉ chứa 1 pallet');
            if (TIERS.some(tier => draftPallets.some(p => p.slot === tier && p.productIds.length !== 1))) throw new Error('Mỗi tầng chỉ được gán đúng 1 mã hàng');
            if (TIERS.some(tier => (draftTierLabels[tier] || '').length > 100)) throw new Error('Nội dung ô tối đa 100 ký tự');
            if (draftBayHeaderLabel.length > 100) throw new Error('Nội dung ô tối đa 100 ký tự');
            if (draftPallets.some(p => !p.label.trim())) throw new Error('Tên pallet không được để trống');
            if (draftPallets.some(p => p.label.trim().length > 40)) throw new Error('Tên pallet tối đa 40 ký tự');
            if (draftPallets.some(p => p.productIds.length === 0)) throw new Error('Mỗi pallet cần ít nhất một mã hàng');
            if (draftPallets.some(p => p.productIds.length > 50)) throw new Error('Mỗi pallet tối đa 50 mã hàng');
            const palletData = (slot?: string) => draftPallets.filter(p => slot === undefined || p.slot === slot).map(p => ({ label: p.label.trim(), items: p.productIds.map(product_id => ({ product_id })) }));
            const data = {
                kind: 'bay', bay_code: editing.bay_code, expected_revision: revision,
                bay_cell_key: bayHeaderInfo(editing.bay_code).cell_key, bay_cell_label: draftBayHeaderLabel,
                tiers: Object.fromEntries(TIERS.map(tier => { const info = bayTierInfo(editing.bay_code, tier); return [tier, { cell_key: info.cell_key, cell_label: draftTierLabels[tier] ?? '', pallets: palletData(tier) }] })),
                floor_pallets: palletData('D')
            };
            const payload = { action: 'save', data };
            const response = await fetch('/api/warehouse-layout', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload), cache: 'no-store' });
            const body = await response.json();
            if (!response.ok) throw new Error(body.error || 'Không thể lưu vị trí kho');
            setPallets(Array.isArray(body.pallets) ? body.pallets : []);
            setCellLabels(body.cell_labels && typeof body.cell_labels === 'object' ? body.cell_labels : {});
            setRevision(String(body.revision || revision));
            setEditing(null); setNotice('Đã lưu cụm vị trí ' + editing.bay_code + '. Tồn kho không thay đổi.');
        } catch (e) { setError(e instanceof Error ? e.message : 'Không thể lưu vị trí kho'); }
        finally { setBusy(false); }
    }
    function renderPalletCard(p: DraftPallet, index: number) {
        const term = deferredSkuSearch[p.key] || '', results = term.trim() ? productIndex.filter(x => matches(x.key, term)).slice(0, 8) : [];
        return <article className="warehouse-pallet-card" key={p.key}>
            <div className="warehouse-pallet-heading"><div><small>{p.slot === 'D' ? 'PALLET' + (index + 1) : 'PALLET TẦNG ' + (p.slot?.slice(1) || index + 1)}</small><input aria-label="Tên pallet" maxLength={40} value={p.label} placeholder="Ví dụ: P1" onChange={e => updatePallet(p.key, { label: e.target.value })} /></div><button type="button" className="warehouse-remove" aria-label="Xóa pallet" disabled={busy} onClick={() => setDraftPallets(rows => rows.filter(x => x.key !== p.key))}><Trash2 size={17} /></button></div>
            <small className="warehouse-field-label">MÃ HÀNG</small>
            {p.productIds.map(id => { const product = productById.get(id); return <div className="warehouse-assigned-product" key={id}><span><b>{product?.code || 'Mã không tồn tại'}</b><small>{product?.name || id}{product?.archived_at ? ' · Đã lưu trữ' : ''}</small></span><button type="button" aria-label="Bỏ mã hàng" disabled={busy} onClick={() => removeProduct(p.key, id)}><X size={16} /></button></div>; })}
            <div className="warehouse-sku-search"><Search size={16} /><input type="search" disabled={p.slot !== 'D' && p.productIds.length >= 1} placeholder={p.slot !== 'D' && p.productIds.length >= 1 ? 'Mỗi tầng chỉ chứa 1 mã hàng' : 'Tìm mã hoặc tên sản phẩm...'} value={skuSearch[p.key] || ''} onChange={e => setSkuSearch(rows => ({ ...rows, [p.key]: e.target.value }))} /></div>
            {results.length > 0 && <div className="warehouse-sku-results">{results.map(({ product }) => <button type="button" key={product.id} disabled={p.productIds.includes(product.id) || (p.slot !== 'D' && p.productIds.length >= 1) || p.productIds.length >= 50} onClick={() => addProduct(p.key, product.id)}><span><b>{product.code}</b><small>{product.name}</small></span><Plus size={16} /></button>)}</div>}
            {term.trim() && results.length === 0 && <small className="warehouse-muted">Không tìm thấy mã hàng.</small>}
        </article>;
    }
    return <section className="warehouse-layout">
        <div className="warehouse-info"><div className="warehouse-info-icon"><MapPin size={18} /></div><div><b>Vị trí kho</b><small>{currentRack.bayCount} khoang · mỗi khoang 3 ô kệ · tối đa 5 pallet phía trước</small></div></div>
        <p className="warehouse-note">Chọn K1–K4, sau đó mở một khoang như K1-01 để chỉnh sửa 3 tầng kệ và các pallet phía trước.</p>
        <div className="warehouse-rack-tabs" role="group" aria-label="Chọn dãy kệ">
            {RACKS.map(item => <button type="button" key={item.id} className={rack === item.id ? 'active' : ''} aria-pressed={rack === item.id} onClick={() => { setRack(item.id); setSearch(''); }}><b>{item.id}</b><small>{item.bayCount} khoang</small></button>)}
        </div>
        <div className="warehouse-searchbar"><Search size={17} /><input type="search" placeholder="Tìm vị trí, mã hàng hoặc tên..." value={search} onChange={e => setSearch(e.target.value)} />{search && <button type="button" aria-label="Xóa tìm kiếm" onClick={() => setSearch('')}><X size={16} /></button>}</div>
        {notice && <p className="warehouse-success">{notice}</p>}
        {error && !editing && <div className="error"><p>{error}</p><button type="button" onClick={() => void loadLayout()}>Thử tải lại</button></div>}
        {loading ? <div className="warehouse-loading">Đang tải vị trí kho…</div> : <div className="warehouse-bay-list">
            {visibleBays.map(bay => {
                const header = bayHeaderInfo(bay), label = cellLabels[header.cell_key] || bay;
                const floor = palletsByLocation.get(bay + '-D') || [];
                const allPallets = [...TIERS.flatMap(tier => palletsByLocation.get(bay + '-' + tier) || []), ...floor];
                const skuCount = new Set(allPallets.flatMap(p => p.items.map(item => item.product_id))).size;
                return <article className="warehouse-bay-card" key={bay}>
                    <button type="button" className="warehouse-bay-card-heading" disabled={!loaded} onClick={() => openBay(bay)} aria-label={'Chỉnh sửa cụm ' + bay}>
                        <span><b>{bay}</b>{label !== bay && <small>{label}</small>}</span><small>{allPallets.length} pallet · {skuCount} mã hàng</small>
                    </button>
                    <div className="warehouse-bay-rack-grid">
                        {TIERS.map(tier => {
                            const info = bayTierInfo(bay, tier), rows = palletsByLocation.get(info.location_code) || [], tierLabel = cellLabels[info.cell_key] || '';
                            const assignedProductId = rows[0]?.items[0]?.product_id, assignedProduct = assignedProductId ? productById.get(assignedProductId) : undefined;
                            return <button type="button" key={tier} className={'warehouse-slot-card' + (rows.length ? ' warehouse-slot-filled' : '')} disabled={!loaded} onClick={() => openBay(bay)} aria-label={'Chỉnh sửa cụm ' + bay + ', kệ tầng ' + tier.slice(1)}>
                                <small>Tầng {tier.slice(1)}</small><b>{assignedProduct?.code || (rows.length ? 'Mã hàng chưa rõ' : 'Trống')}</b>{assignedProduct && <span>{assignedProduct.name}</span>}{tierLabel && <span>{tierLabel}</span>}
                            </button>;
                        })}
                    </div>
                    <div className="warehouse-bay-floor-preview">
                        <div className="warehouse-bay-slot-heading"><b>PALLET PHÍA TRƯỚC</b><small>{floor.length}/{FLOOR_PALLET_LIMIT}</small></div>
                        {floor.length > 0 ? <div className="warehouse-floor-list">{floor.map((p, index) => <button type="button" key={p.id} disabled={!loaded} onClick={() => openBay(bay)} aria-label={'Chỉnh sửa pallet' + (index + 1) + ' của ' + bay}><b>{p.label}</b><small>{p.items.length} mã hàng</small></button>)}</div> : <small className="warehouse-floor-empty">Chưa có pallet phía trước.</small>}
                        <button type="button" className="warehouse-add-pallet full" disabled={!loaded || floor.length >= FLOOR_PALLET_LIMIT} onClick={() => openBay(bay, true)}><Plus size={16} />Thêm pallet</button>
                    </div>
                </article>;
            })}
            {visibleBays.length === 0 && <p className="warehouse-empty">Không tìm thấy vị trí phù hợp.</p>}
        </div>}
        {editing && <div className="warehouse-edit-overlay" onClick={() => !busy && setEditing(null)}>
            <section className="warehouse-edit-panel" role="dialog" aria-modal="true" aria-label={'Chỉnh sửa cụm ' + editing.title} onClick={e => e.stopPropagation()}>
                <div className="warehouse-edit-heading"><div><small>CỤM KỆ VÀ PALLET</small><h2>{editing.title}</h2><span>3 ô kệ · tối đa 5 pallet phía trước</span></div><button type="button" aria-label="Đóng" disabled={busy} onClick={() => setEditing(null)}><X size={20} /></button></div>
                <p className="warehouse-note">Mỗi tầng kệ chứa tối đa một pallet. Pallet phía trước thuộc riêng {editing.bay_code}.</p>
                <label className="warehouse-field-label" htmlFor="warehouse-bay-label">TÊN / GHI CHÚ KHOANG</label><input id="warehouse-bay-label" maxLength={100} value={draftBayHeaderLabel} onChange={e => setDraftBayHeaderLabel(e.target.value)} />
                {TIERS.map(tier => { const rows = draftPallets.filter(p => p.slot === tier); return <section className="warehouse-bay-slot" key={tier}><div className="warehouse-bay-slot-heading"><b>TẦNG {tier.slice(1)}</b><small>{rows.length}/1 pallet</small></div><label className="warehouse-field-label" htmlFor={'warehouse-label-' + tier}>TÊN / GHI CHÚ TẦNG</label><input id={'warehouse-label-' + tier} maxLength={100} value={draftTierLabels[tier] || ''} onChange={e => setDraftTierLabels(labels => ({ ...labels, [tier]: e.target.value }))} />{rows.map(renderPalletCard)}{rows.length === 0 && <button type="button" className="warehouse-add-pallet full" disabled={busy} onClick={() => addPallet(tier)}><Plus size={17} /> Thêm pallet tầng {tier.slice(1)}</button>}</section> })}
                {(() => { const rows = draftPallets.filter(p => p.slot === 'D'); return <section className="warehouse-bay-slot warehouse-bay-floor"><div className="warehouse-bay-slot-heading"><b>PALLET PHÍA TRƯỚC</b><small>{rows.length}/{FLOOR_PALLET_LIMIT}</small></div>{rows.map((p, index) => renderPalletCard(p, index))}<button type="button" className="warehouse-add-pallet full" disabled={busy || rows.length >= FLOOR_PALLET_LIMIT} onClick={() => addPallet('D')}><Plus size={17} />Thêm pallet phía trước</button></section> })()}
                {error && <div className="error"><p>{error}</p><button type="button" disabled={busy} onClick={() => { setEditing(null); void loadLayout(); }}>Tải lại dữ liệu</button></div>}
                <div className="warehouse-edit-actions"><button type="button" disabled={busy} onClick={() => setEditing(null)}>Hủy</button><button type="button" className="primary" disabled={busy || !online} onClick={() => void saveBay()}><Save size={17} />{busy ? 'Đang lưu…' : 'Lưu cụm'}</button></div>
                {!online && <small className="warehouse-muted">Cần kết nối mạng để lưu thay đổi.</small>}
            </section>
        </div>}
    </section>;
}
