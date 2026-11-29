// Audit-only: metadata GET and CORS OPTIONS. Never sends SQL or invokes an RPC/action.
import { readFileSync, writeFileSync } from 'node:fs';
const env=Object.fromEntries(readFileSync('.env.local','utf8').split(/\r?\n/).map(l=>l.trim().match(/^([A-Z_][A-Z_0-9]*)\s*=\s*(.*)$/)).filter(Boolean).map(([,k,v])=>[k,v.replace(/^(['"])(.*)\1$/,'$2')]));
const project=readFileSync('../coop_backend/supabase/.temp/project-ref','utf8').trim();
const base=new URL(env.NEXT_PUBLIC_SUPABASE_URL);
if(base.href!==`https://${project}.supabase.co/`)throw new Error('Target does not match the linked HTTPS project.');
const tables=['loan_applications','members','admin_activity_logs','admin_action_grants','admin_security_attempts','notifications','loan_policy_settings','loan_documents'];
const functions=['loan_rejection_capability','reject_loan_application','loan_rejection_details','is_active_secure_admin','issue_admin_action_grant','consume_admin_action_grant','is_admin_security_rate_limited','record_admin_security_failure','clear_admin_security_failures','release_loan','release_approved_loan','process_loan_approval'];
const authHeaders=key=>({apikey:key,...(key?.split('.').length===3?{Authorization:`Bearer ${key}`}:{})});
async function get(label,path,headers={},method='GET'){
 try{
  const response=await fetch(new URL(path,base),{method,headers,redirect:'error',signal:AbortSignal.timeout(15000)});
  const result={label,method,path,status:response.status,ok:response.ok};
  if(method==='OPTIONS')return {...result,allowOrigin:response.headers.get('access-control-allow-origin'),allowMethods:response.headers.get('access-control-allow-methods'),allowHeaders:response.headers.get('access-control-allow-headers')};
  if(!response.ok)return result;
  const data=await response.json();
  if(path==='/auth/v1/health')return {...result,version:typeof data.version==='string'?data.version:null};
  const definitions=data.definitions??data.components?.schemas??{};
  return {...result,metadataOnly:true,definitionCount:Object.keys(definitions).length,
   tables:Object.fromEntries(tables.map(name=>{const d=definitions[name];return [name,d?{columns:Object.fromEntries(Object.entries(d.properties??{}).map(([column,v])=>[column,{type:v.type??null,format:v.format??null,enum:v.enum??null}])),required:d.required??[]}:null];})),
   functions:Object.fromEntries(functions.map(name=>{const d=data.paths?.[`/rpc/${name}`];return [name,d?{methods:Object.keys(d),arguments:d.post?.parameters?.filter(p=>p.in==='body').map(p=>p.schema)??d.get?.parameters??[]}:null];}))};
 }catch(error){return {label,method,path,ok:false,error:error?.name??'Error',networkCode:error?.cause?.code??null};}
}
const publicKey=env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY??env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
const results=await Promise.all([
 get('auth-health','/auth/v1/health',authHeaders(publicKey)),
 get('public-schema-metadata','/rest/v1/',{...authHeaders(publicKey),Accept:'application/openapi+json'}),
 ...(env.SUPABASE_SERVICE_ROLE_KEY?[get('service-schema-metadata','/rest/v1/',{...authHeaders(env.SUPABASE_SERVICE_ROLE_KEY),Accept:'application/openapi+json'})]:[]),
 get('secure-action-cors','/functions/v1/secure-admin-action',{Origin:'http://localhost:3000','Access-Control-Request-Method':'POST','Access-Control-Request-Headers':'authorization,apikey,content-type,x-client-info'},'OPTIONS')
]);
const snapshot={checkedAt:new Date().toISOString(),project,host:base.host,submittedSql:false,invokedRpc:false,results};
writeFileSync('docs/loan-rejection-readiness/remote-metadata.json',JSON.stringify(snapshot,null,2));
for(const {tables,functions,...result}of results)console.log(JSON.stringify({...result,...(tables?{visibleTables:Object.entries(tables).filter(([,v])=>v).map(([k])=>k),visibleFunctions:Object.entries(functions).filter(([,v])=>v).map(([k])=>k)}:{})}));
