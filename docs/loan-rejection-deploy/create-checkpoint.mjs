// Creates an encrypted, feature-scoped recovery snapshot only after explicit approval.
import {readFileSync,writeFileSync,mkdirSync} from 'node:fs';
import {randomBytes,createCipheriv,createDecipheriv,createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
const cli='C:/Users/zylcee/AppData/Local/npm-cache/_npx/0e23c24576954b26/node_modules/@supabase/cli-windows-x64/bin/supabase.exe';
function dpapi(data,mode){
 const method=mode==='protect'?'Protect':'Unprotect';
 const script=`Add-Type -AssemblyName System.Security; $bytes=[Convert]::FromBase64String([Console]::In.ReadToEnd().Trim()); [Convert]::ToBase64String([System.Security.Cryptography.ProtectedData]::${method}($bytes,$null,[System.Security.Cryptography.DataProtectionScope]::CurrentUser))`;
 const result=spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command',script],{input:data.toString('base64'),encoding:'utf8',windowsHide:true});
 if(result.status!==0)throw new Error('Windows user-bound checkpoint encryption failed');
 return Buffer.from(result.stdout.trim(),'base64');
}
function encrypt(buffer){
 const key=randomBytes(32),iv=randomBytes(12),cipher=createCipheriv('aes-256-gcm',key,iv);
 const ciphertext=Buffer.concat([cipher.update(buffer),cipher.final()]);
 const value={version:1,project:'jhgsqvxlvwhrwpcekvpq',createdAt:new Date().toISOString(),algorithm:'AES-256-GCM + Windows CurrentUser DPAPI',key:dpapi(key,'protect').toString('base64'),iv:iv.toString('base64'),tag:cipher.getAuthTag().toString('base64'),ciphertext:ciphertext.toString('base64')};key.fill(0);return value;
}
function decrypt(value){const key=dpapi(Buffer.from(value.key,'base64'),'unprotect'),decipher=createDecipheriv('aes-256-gcm',key,Buffer.from(value.iv,'base64'));decipher.setAuthTag(Buffer.from(value.tag,'base64'));const data=Buffer.concat([decipher.update(Buffer.from(value.ciphertext,'base64')),decipher.final()]);key.fill(0);return data;}
if(process.argv.includes('--self-test')){
 const data=Buffer.from('synthetic recovery checkpoint');const restored=decrypt(encrypt(data));if(!restored.equals(data))throw new Error('Checkpoint roundtrip failed');console.log('Synthetic encrypted checkpoint and Windows-user decryption roundtrip passed. No hosted request.');
}else if(process.argv[2]==='--verify'){
 const value=JSON.parse(readFileSync(process.argv[3],'utf8'));const clear=decrypt(value);const data=JSON.parse(clear.toString());console.log(JSON.stringify({project:value.project,capturedAt:data.captured_at,counts:data.counts,verified:true,financialRowsPrinted:false}));clear.fill(0);
}else{
 if(!process.argv.includes('--approved'))throw new Error('Explicit backup/deployment approval required before snapshot export');
 const sql=`select pg_catalog.jsonb_build_object('captured_at',pg_catalog.clock_timestamp(),'counts',pg_catalog.jsonb_build_object('loans',(select count(*) from public.loan_applications),'audits',(select count(*) from public.admin_activity_logs),'notifications',(select count(*) from public.notifications)),'loan_applications',(select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(t)),'[]'::jsonb) from public.loan_applications t),'admin_activity_logs',(select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(t)),'[]'::jsonb) from public.admin_activity_logs t),'notifications',(select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(t)),'[]'::jsonb) from public.notifications t)) as checkpoint`;
 const result=spawnSync(cli,['db','query','--linked','--project-ref','jhgsqvxlvwhrwpcekvpq','--workdir','C:/Users/zylcee/Desktop/COOP/coop_backend','--output','json',sql],{encoding:'utf8',timeout:120000,maxBuffer:128*1024*1024,windowsHide:true});
 if(result.status!==0)throw new Error('Read-only recovery snapshot export failed; do not deploy');
 const wrapped=JSON.parse(result.stdout);const data=Buffer.from(JSON.stringify(wrapped.rows[0].checkpoint));const value=encrypt(data);const restored=decrypt(value);
 if(!restored.equals(data))throw new Error('Recovery snapshot roundtrip failed; do not deploy');
 const captured=JSON.parse(restored.toString());mkdirSync('.private-deployment',{recursive:true});const path=`.private-deployment/rejection-${Date.now()}.enc.json`;writeFileSync(path,JSON.stringify(value));
 console.log(JSON.stringify({path,project:value.project,capturedAt:captured.captured_at,counts:captured.counts,sha256:createHash('sha256').update(readFileSync(path)).digest('hex'),verified:true,plaintextSaved:false}));data.fill(0);restored.fill(0);
}
