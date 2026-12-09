// 언리미티드 핏: 메시지 번역 서버 함수 (Supabase Edge Function)
//
// 앱 → { message_id, target: 'en' | 'ko' } → 번역문
//  1. 로그인한 사용자가 그 대화방 사람인지 확인
//  2. 이미 번역한 적 있으면 저장된 번역을 바로 돌려줌 (비용 X)
//  3. 없으면 번역 서비스(Gemini 또는 DeepL)로 번역 → 저장 → 돌려줌
//
// 번역 서비스 설정 (Supabase 대시보드 → Edge Functions → Secrets)
//   TRANSLATE_PROVIDER = gemini  또는  deepl
//   GEMINI_API_KEY     = (Gemini 유료 키)       ← gemini 일 때
//   GEMINI_MODEL       = (선택, 기본 gemini-2.5-flash)
//   DEEPL_API_KEY      = (DeepL API Pro 키)      ← deepl 일 때
//   TRANSLATE_DAILY_LIMIT = (선택, 사용자 1명 하루 최대 번역 수, 기본 300)
// 키가 없으면 "not_configured" 를 돌려줘요 → 앱에 "번역 준비 중" 표시

import { createClient } from 'npm:@supabase/supabase-js@2';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json' },
  });
}

const HANGUL = /[가-힣]/g;
const LATIN = /[A-Za-z]/g;

/// 이미 목표 언어로 쓴 글인지 (번역할 필요 없음)
function alreadyIn(text: string, target: 'en' | 'ko'): boolean {
  const ko = (text.match(HANGUL) ?? []).length;
  const en = (text.match(LATIN) ?? []).length;
  if (target === 'en') return ko === 0;
  return ko > 0 && ko >= en / 3;
}

async function viaGemini(text: string, target: 'en' | 'ko'): Promise<string> {
  const key = Deno.env.get('GEMINI_API_KEY');
  if (!key) throw new Error('not_configured');
  const model = Deno.env.get('GEMINI_MODEL') || 'gemini-2.5-flash';
  const lang = target === 'en' ? 'English' : 'Korean';
  const prompt =
    `Translate this chat message between a fitness coach and an athlete into natural ${lang}. ` +
    `Keep the tone and emojis. Keep training terms like RPE, 1RM, kg, sets and reps as they are commonly written. ` +
    `Reply with the translation only.\n\n${text}`;
  const res = await fetch(
    `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'x-goog-api-key': key },
      body: JSON.stringify({
        contents: [{ role: 'user', parts: [{ text: prompt }] }],
        generationConfig: { temperature: 0.2 },
      }),
    },
  );
  if (!res.ok) throw new Error(`gemini ${res.status}: ${await res.text()}`);
  const data = await res.json();
  const out = (data?.candidates?.[0]?.content?.parts ?? [])
    .map((p: { text?: string }) => p.text ?? '')
    .join('')
    .trim();
  if (!out) throw new Error('gemini: empty result');
  return out;
}

async function viaDeepL(text: string, target: 'en' | 'ko'): Promise<string> {
  const key = Deno.env.get('DEEPL_API_KEY');
  if (!key) throw new Error('not_configured');
  // ":fx" 로 끝나는 키는 무료 플랜 주소
  const host = key.endsWith(':fx') ? 'api-free.deepl.com' : 'api.deepl.com';
  const res = await fetch(`https://${host}/v2/translate`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `DeepL-Auth-Key ${key}` },
    body: JSON.stringify({ text: [text], target_lang: target === 'en' ? 'EN-US' : 'KO' }),
  });
  if (!res.ok) throw new Error(`deepl ${res.status}: ${await res.text()}`);
  const data = await res.json();
  const out = (data?.translations?.[0]?.text ?? '').trim();
  if (!out) throw new Error('deepl: empty result');
  return out;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return json({ error: 'method' }, 405);

  const url = Deno.env.get('SUPABASE_URL')!;
  const admin = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
    auth: { persistSession: false },
  });

  // 로그인한 사용자 확인
  const jwt = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  const { data: u } = await admin.auth.getUser(jwt);
  if (!u?.user) return json({ error: 'login' }, 401);

  let body: { message_id?: string; target?: string };
  try {
    body = await req.json();
  } catch {
    return json({ error: 'bad_request' }, 400);
  }
  const target = body.target === 'ko' ? 'ko' : body.target === 'en' ? 'en' : null;
  if (!body.message_id || !target) return json({ error: 'bad_request' }, 400);

  // 그 대화방 사람만
  const { data: msg } = await admin
    .from('messages')
    .select('id, body, chat_rooms!inner(user_a, user_b)')
    .eq('id', body.message_id)
    .maybeSingle();
  const room = msg?.chat_rooms as unknown as { user_a: string; user_b: string } | undefined;
  if (!msg || !room || (room.user_a !== u.user.id && room.user_b !== u.user.id)) {
    return json({ error: 'not_found' }, 404);
  }

  // 이미 그 언어면 그대로
  if (alreadyIn(msg.body, target)) return json({ text: msg.body, same: true });

  // 저장된 번역
  const { data: cached } = await admin
    .from('message_translations')
    .select('body')
    .eq('message_id', msg.id)
    .eq('lang', target)
    .maybeSingle();
  if (cached) return json({ text: cached.body, cached: true });

  const provider = (Deno.env.get('TRANSLATE_PROVIDER') ?? '').toLowerCase();
  if (provider !== 'gemini' && provider !== 'deepl') {
    return json({ error: 'not_configured' }, 503);
  }

  // 하루 사용량 제한 (요금 폭탄 방지)
  const limit = Number(Deno.env.get('TRANSLATE_DAILY_LIMIT') ?? '300');
  const since = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
  const { count } = await admin
    .from('message_translations')
    .select('message_id', { count: 'exact', head: true })
    .eq('requested_by', u.user.id)
    .gte('created_at', since);
  if ((count ?? 0) >= limit) return json({ error: 'limit' }, 429);

  let text: string;
  try {
    text = provider === 'gemini' ? await viaGemini(msg.body, target) : await viaDeepL(msg.body, target);
  } catch (e) {
    const m = String(e instanceof Error ? e.message : e);
    if (m === 'not_configured') return json({ error: 'not_configured' }, 503);
    console.error(m);
    return json({ error: 'provider' }, 502);
  }

  await admin.from('message_translations').upsert({
    message_id: msg.id,
    lang: target,
    body: text.slice(0, 6000),
    provider,
    requested_by: u.user.id,
  });
  return json({ text });
});
