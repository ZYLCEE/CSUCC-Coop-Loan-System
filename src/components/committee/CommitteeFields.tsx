import type {ReactNode} from "react";
export function CommitteeField({label,children,id,error,required=false,className=""}:{label:string;children:ReactNode;id?:string;error?:string;required?:boolean;className?:string}){
 const labelContent=<>{label}{required&&<span className="ml-1 text-status-danger" aria-hidden="true">*</span>}</>;
 if(id)return <div className={`flex min-w-0 flex-col gap-1 text-support font-medium ${className}`}><label htmlFor={id}>{labelContent}</label>{children}{error&&<p id={id+"-error"} className="text-caption text-status-danger">{error}</p>}</div>;
 return <label className={`flex min-w-0 flex-col gap-1 text-support font-medium ${className}`}>{labelContent}{children}</label>;
}
