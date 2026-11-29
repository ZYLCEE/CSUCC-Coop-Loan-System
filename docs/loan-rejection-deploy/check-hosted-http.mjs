import {readFileSync,writeFileSync} from 'node:fs';
const e=Object.fromEntries(readFileSync('.env.local','utf8').split(/\r?\n/).map(l=>l.match(/^([A-Z_][A-Z_0-9]*)\s*=\s*(.*)$/)).filter(Boolean).map(([,k,v])=>[k,v.trim().replace(/^(['"])(.*)\1$/,'$2')]));
const base='https://jhgsqvxlvwhrwpcekvpq.supabase.co';const headers={apikey:e.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY??e.NEXT_PUBLIC_SUPABASE_ANON_KEY};const out=[];
for(const [name,path,options] of [
 ['no-user-capability','/functions/v1/secure-admin-action',{method:'POST',headers:{...headers,'Content-Type':'application/json'},body:JSON.stringify({mode:'loan-rejection-capability'})}],
 ['invalid-user-capability','/functions/v1/secure-admin-action',{method:'POST',headers:{...headers,Authorization:'Bearer invalid-verification-token','Content-Type':'application/json'},body:JSON.stringify({mode:'loan-rejection-capability'})}],
 ['localhost-cors','/functions/v1/secure-admin-action',{method:'OPTIONS',headers:{Origin:'http://localhost:3000','Access-Control-Request-Method':'POST','Access-Control-Request-Headers':'authorization,apikey,content-type,x-client-info'}}]
]){const r=await fetch(base+path,{...options,redirect:'error',signal:AbortSignal.timeout(20000)});out.push({name,status:r.status,allowOrigin:r.headers.get('access-control-allow-origin')});}
const key=e.SUPABASE_SERVICE_ROLE_KEY;const r=await fetch(base+'/rest/v1/',{headers:{apikey:key,...(key.split('.').length===3?{Authorization:'Bearer '+key}:{}),Accept:'application/openapi+json'},redirect:'error',signal:AbortSignal.timeout(20000)});const spec=await r.json();out.push({name:'rejection-rpc-schema',status:r.status,visible:['loan_rejection_capability','reject_loan_application','loan_rejection_details'].filter(n=>!!spec.paths?.['/rpc/'+n])});
try{const local=await fetch('http://localhost:3000/super-admin/loan-applications',{redirect:'manual',signal:AbortSignal.timeout(20000)});out.push({name:'local-frontend-route',status:local.status});}catch{out.push({name:'local-frontend-route',status:'unreachable-from-tool'});}
writeFileSync('docs/loan-rejection-deploy/post-deployment-http.json',JSON.stringify({checkedAt:new Date().toISOString(),results:out},null,2));console.log(JSON.stringify(out));
if(out[0].status!==401||out[1].status!==401||out[2].status!==200||out[3].visible.length!==3)process.exitCode=1;
