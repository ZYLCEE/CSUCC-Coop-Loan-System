import {createClient} from "@supabase/supabase-js";
import {isActiveAdministrator} from "@/lib/adminPrivileges";

const reply=(value:unknown,status=200)=>Response.json(value,{status,headers:{"Cache-Control":"no-store"}});
const emailPattern=/^[A-Za-z0-9.!#$%&'*+\/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+$/;

export async function POST(request:Request){
 try{
  const url=process.env.NEXT_PUBLIC_SUPABASE_URL,secret=process.env.SUPABASE_SERVICE_ROLE_KEY,key=process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY??process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY,token=request.headers.get("authorization")?.match(/^Bearer (.+)$/)?.[1];
  if(!url||!secret||!key)return reply({error:"Email availability checks are unavailable."},503);
  if(!token)return reply({error:"Sign in again to check this email."},401);
  const admin=createClient(url,secret,{auth:{persistSession:false,autoRefreshToken:false}}),auth=await admin.auth.getUser(token);
  if(auth.error||!auth.data.user)return reply({error:"Your session expired. Sign in again."},401);
  if(!isActiveAdministrator(auth.data.user)||auth.data.user.app_metadata.role!=="super_admin")return reply({error:"Super Admin access is required to create member accounts."},403);
  const raw=await request.text();if(raw.length>1000)return reply({error:"Invalid email check."},413);
  const body=JSON.parse(raw) as {email?:unknown},email=typeof body.email==="string"?body.email.trim().toLowerCase():"";
  if(email.length>100||!emailPattern.test(email))return reply({error:"Enter a valid email address."},400);
  const session=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:{Authorization:`Bearer ${token}`}}});
  const result=await session.rpc("admin_member_email_available",{p_email:email,p_actor_id:auth.data.user.id});
  if(result.error){console.error("Member email availability check failed:",result.error.message);return reply({error:"Email availability could not be checked. Retry before creating the account."},503);}
  return reply({available:result.data===true});
 }catch{return reply({error:"Email availability could not be checked. Retry."},400);}
}
