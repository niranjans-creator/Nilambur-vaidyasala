// Public browser credentials from Supabase dashboard > Project Settings > API.
// The publishable/anon key is fetched from the deployment's public configuration endpoint.
import {createClient} from "https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.45.4/+esm";
const response=await fetch("/api/public-config",{cache:"no-store"});
if(!response.ok)throw new Error("Supabase configuration is unavailable");
const config=await response.json();
if(typeof config.supabaseUrl!=="string"||typeof config.supabaseAnonKey!=="string")throw new Error("Supabase configuration is invalid");
export const sb=createClient(config.supabaseUrl,config.supabaseAnonKey);
