window.STUDINGO_CONFIG = {
  SUPABASE_URL: "https://mxvlhbtltorqqswvjhjh.supabase.co",
  SUPABASE_ANON_KEY: "sb_publishable_spl4sTMxNTMu4B-aj_2WVw_i7FYrmF9",
};

if (!window.supabase || typeof window.supabase.createClient !== "function") {
  throw new Error("تعذر تحميل مكتبة Supabase.");
}

const fetchWithoutCache = (input, init = {}) =>
  window.fetch(input, { ...init, cache: "no-store" });

window.STUDINGO_SUPABASE = window.supabase.createClient(
  window.STUDINGO_CONFIG.SUPABASE_URL,
  window.STUDINGO_CONFIG.SUPABASE_ANON_KEY,
  { global: { fetch: fetchWithoutCache } }
);
