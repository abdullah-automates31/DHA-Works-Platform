// Changes the worker's profile picture from Settings. The file goes to the worker's own folder in the private
// worker-media bucket, then update_my_profile points avatar_path at it. The photo they sent for verification
// (verification_documents) is never touched, so staff keep what they approved. Injectable client for unit tests.
import { buildPath, checkFile } from '../documents/files.ts';
import { isNetworkError } from '../../lib/networkError.ts';

export type PhotoErrorKey = 'settings.errors.photoType' | 'settings.errors.photoSize' | 'settings.errors.network' | 'settings.errors.generic';
export type PhotoResult = { ok: true; path: string } | { ok: false; key: PhotoErrorKey };

type Err = { name?: string; message?: string; statusCode?: string | number } | null;
export type PhotoClient = {
  upload(path: string, bytes: ArrayBuffer, contentType: string): PromiseLike<{ error: Err }>;
  setAvatar(path: string): PromiseLike<{ error: Err }>;
  /** The picture the profile points at now; null when it could not be read. Asked only when the answer of setAvatar was lost. */
  savedAvatar?(): PromiseLike<{ path: string | null } | null>;
  /** Deletes a file the save did not keep (0124 audit: a failed save used to leave its upload behind). Optional for tests. */
  remove?(path: string): PromiseLike<unknown>;
};

function errorKey(error: Err): PhotoErrorKey {
  const text = `${error?.name ?? ''} ${error?.message ?? ''}`.toLowerCase();
  if (text.includes('exceeded') || text.includes('too large') || String(error?.statusCode) === '413') return 'settings.errors.photoSize';
  if (isNetworkError(error)) return 'settings.errors.network';
  return 'settings.errors.generic';
}

export async function saveProfilePhoto(
  client: PhotoClient,
  input: { userId: string; mime: string | null | undefined; bytes: ArrayBuffer; now?: number; random?: string },
): Promise<PhotoResult> {
  const check = checkFile('profile_photo', input.mime, input.bytes.byteLength);
  if (!check.ok) return { ok: false, key: check.reason === 'size' ? 'settings.errors.photoSize' : 'settings.errors.photoType' };
  const path = buildPath(input.userId, 'profile_photo', check.extension, input.now ?? Date.now(), input.random ?? Math.random().toString(16).slice(2, 10));
  try {
    const uploaded = await client.upload(path, input.bytes, input.mime ?? 'image/jpeg');
    if (uploaded.error) return { ok: false, key: errorKey(uploaded.error) };
    const saved = await client.setAvatar(path).then(
      (value) => value,
      (thrown: unknown) => ({ error: { name: thrown instanceof Error ? thrown.name : 'Error', message: 'network request failed' } as Err }),
    );
    if (saved.error) {
      // The answer was lost, not refused: the profile may already point at the new picture. Deleting it then would leave the
      // profile without a photo (worker-media does not protect a picture in use), so look first; when that fails too, keep the file.
      if (client.savedAvatar && errorKey(saved.error) === 'settings.errors.network') {
        const now = await Promise.resolve(client.savedAvatar()).catch(() => null);
        if (now?.path === path) return { ok: true, path };
        if (!now) return { ok: false, key: 'settings.errors.network' };
      }
      // The file is in storage but the profile does not point at it: remove it so it does not count against the upload limit.
      await Promise.resolve(client.remove?.(path)).catch(() => undefined);
      return { ok: false, key: errorKey(saved.error) };
    }
    return { ok: true, path };
  } catch (thrown) {
    return { ok: false, key: errorKey({ name: thrown instanceof Error ? thrown.name : 'Error', message: 'network request failed' }) };
  }
}

/** A picture already in memory as a data link, so it can be shown before it is saved. */
export function toDataUri(bytes: ArrayBuffer, mime = 'image/jpeg'): string {
  const view = new Uint8Array(bytes);
  let binary = '';
  for (let i = 0; i < view.length; i += 0x8000) binary += String.fromCharCode(...view.subarray(i, i + 0x8000));
  return `data:${mime};base64,${btoa(binary)}`;
}
