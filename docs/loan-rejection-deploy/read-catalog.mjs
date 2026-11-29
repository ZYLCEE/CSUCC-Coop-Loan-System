import {readFileSync,writeFileSync,mkdirSync} from 'node:fs';
import {spawnSync} from 'node:child_process';
const statements=JSON.parse(readFileSync('docs/loan-rejection-deploy/read-only-statements.json','utf8'));
const cli='C:/Users/zylcee/AppData/Local/npm-cache/_npx/0e23c24576954b26/node_modules/@supabase/cli-windows-x64/bin/supabase.exe';
mkdirSync('docs/loan-rejection-deploy/checks',{recursive:true});
const results=[];
for(let i=0;i<statements.length;i++){
 const sql=statements[i];if(!/^select\s/i.test(sql))throw new Error('Only approved SELECT statements accepted');
 const run=spawnSync(cli,['db','query','--linked','--project-ref','jhgsqvxlvwhrwpcekvpq','--workdir','C:/Users/zylcee/Desktop/COOP/coop_backend','--output','json',sql],{encoding:'utf8',timeout:45000,maxBuffer:8*1024*1024});
 let output;try{output=JSON.parse(run.stdout);}catch{output={error:'Catalog query did not return valid JSON'};}
 const encoded=JSON.stringify(output);const secretPattern=/(?:sb_secret_[A-Za-z0-9_-]+|sbp_[A-Za-z0-9]{20,}|eyJ[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{10,})/g;
 const redacted=encoded.replace(secretPattern,'[REDACTED]');
 const result={index:i+1,ok:run.status===0,rows:output.rows??[],...(run.status!==0?{error:output.error??'CLI query failed'}:{}),redacted:redacted!==encoded};
 results.push(result);writeFileSync(`docs/loan-rejection-deploy/checks/catalog-${i+1}.json`,redacted);console.log(`Read-only catalog check ${i+1}/${statements.length}: ${result.ok?'OK':'FAILED'} (${result.rows.length} rows)`);
}
writeFileSync('docs/loan-rejection-deploy/checks/summary.json',JSON.stringify(results.map(({rows,...result})=>({...result,rowCount:rows.length})),null,2));
if(results.some(x=>!x.ok))process.exitCode=1;
