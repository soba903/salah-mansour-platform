// Supabase > Edge Functions > اسمها get-file
import { createClient } from "npm:@supabase/supabase-js@2";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, content-type" };
Deno.serve(async req => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const { phone, pass, id, kind } = await req.json();
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data } = await db.rpc("api", { d: { action: "login", phone, pass } });
  const v = data?.videos?.find((x: any) => x.id === id);
  const name = v?.url ? (kind === "pdf" ? v.pdf : v.url) : null;
  if (!name) return Response.json({ url: null }, { status: 403, headers: cors });
  const signed = await db.storage.from("lectures").createSignedUrl(name, 10800);
  return Response.json({ url: signed.data?.signedUrl ?? null }, { headers: cors });
});