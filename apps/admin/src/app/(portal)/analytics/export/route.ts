import { requireAdmin } from '@/lib/auth';
import { csvFileName, parseExportKind, parseExportRange, toCsv } from '@/features/analytics/rules';

// One CSV download (migration 0111, docs/ANALYTICS.md section 9). The database picks the columns (never a phone, CNIC,
// email, address, plot, lane, payment reference or file path), caps the list at 10,000 rows, allows 10 exports per admin
// per hour and writes one audit row per export. Here the rows only become a file: formula-safe cells, UTF-8 with a BOM.
// Links to this route are plain <a> links, never prefetched, so no export is ever made without a click. They have no download
// attribute: with it the browser saved the refusal below as a file, or showed nothing, instead of opening the message.
export async function GET(request: Request) {
  const { supabase } = await requireAdmin();
  const params = new URL(request.url).searchParams;
  const kind = parseExportKind(params.get('kind'));
  const range = parseExportRange(params.get('range'));
  const back = (e: string) => Response.redirect(new URL(`/analytics?e=${e}`, request.url), 303);
  if (!kind || !range) return back('export');

  const { data, error } = await supabase.rpc('admin_analytics_export', { p_kind: kind, p_range: range });
  if (error) return back(error.code === '54000' ? 'limit' : 'export');
  const reply = (data ?? {}) as { rows?: unknown; columns?: unknown; truncated?: unknown; day_from?: unknown; day_to?: unknown };
  const columns = Array.isArray(reply.columns) ? reply.columns.filter((c): c is string => typeof c === 'string') : undefined;
  const rows = Array.isArray(reply.rows) ? (reply.rows as Record<string, unknown>[]) : [];
  const truncated = reply.truncated === true;
  const name = csvFileName(kind, typeof reply.day_from === 'string' ? reply.day_from : null, typeof reply.day_to === 'string' ? reply.day_to : null, truncated);

  return new Response(toCsv(rows, columns), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="${name}"`,
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}
