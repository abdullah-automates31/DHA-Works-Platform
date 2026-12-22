import { supabase } from '@/lib/supabase';

import { VOICE_MIME, buildVoicePath } from './rules';
import { dropVoice, type VoiceClient } from './voice';

/** The worker's own voice files in worker-media, and which one the profile uses. */
export function voiceStorage(userId: string): VoiceClient {
  const deleteVoice = (path: string) => supabase.storage.from('worker-media').remove([path]);
  return {
    deleteVoice,
    uploadVoice: async (bytes) => {
      const path = buildVoicePath(userId, Date.now(), Math.random().toString(16).slice(2, 10));
      const { error } = await supabase.storage.from('worker-media').upload(path, bytes, { contentType: VOICE_MIME, upsert: false });
      // The file may have arrived although the answer did not.
      if (error) dropVoice({ deleteVoice }, path);
      return { path: error ? null : path, error };
    },
    savedVoice: async () => {
      const { data, error } = await supabase.from('worker_details').select('voice_intro_path').maybeSingle();
      return error ? null : { path: data?.voice_intro_path ?? null };
    },
  };
}
