export type StockAction='movement'|'paired_out'|'bulk_out';
export type Pending={id:string;action:StockAction;data:Record<string,unknown>;createdAt:string;error?:string};
const DB='packaging2027-offline-v1';
function openDB():Promise<IDBDatabase>{return new Promise((resolve,reject)=>{const r=indexedDB.open(DB,1);r.onupgradeneeded=()=>{const db=r.result;if(!db.objectStoreNames.contains('queue'))db.createObjectStore('queue',{keyPath:'id'});if(!db.objectStoreNames.contains('cache'))db.createObjectStore('cache')};r.onsuccess=()=>resolve(r.result);r.onerror=()=>reject(r.error);r.onblocked=()=>reject(new Error('Bộ nhớ offline đang bị khóa'))})}
async function access<T>(store:string,mode:IDBTransactionMode,fn:(s:IDBObjectStore)=>IDBRequest<T>):Promise<T>{const db=await openDB();return new Promise((resolve,reject)=>{let tx:IDBTransaction;try{tx=db.transaction(store,mode);const r=fn(tx.objectStore(store));tx.oncomplete=()=>{db.close();resolve(r.result)};tx.onerror=tx.onabort=()=>{db.close();reject(tx.error||new Error('Không thể lưu dữ liệu offline'))}}catch(e){db.close();reject(e)}})}
export const pendingList=async()=>((await access<Pending[]>('queue','readonly',s=>s.getAll())).sort((a,b)=>a.createdAt.localeCompare(b.createdAt)||a.id.localeCompare(b.id)));
export const pendingPut=(v:Pending)=>access('queue','readwrite',s=>s.put(v));
export const pendingRemove=(id:string)=>access('queue','readwrite',s=>s.delete(id));
export const readSnapshot=()=>access<unknown>('cache','readonly',s=>s.get('inventory'));
export const writeSnapshot=(v:unknown)=>access('cache','readwrite',s=>s.put(v,'inventory'));
export const clearSnapshot=()=>access('cache','readwrite',s=>s.delete('inventory'));
