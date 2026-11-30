// Pure, testable adapter for the official Places API (New).
export class PlacesError extends Error {
  status: number;
  code: string;
  constructor(status: number, code: string) { super(code); this.status = status; this.code = code; }
}
export function searchInput(value: unknown): { textQuery: string; pageToken?: string } {
  if (!value || typeof value !== 'object') throw new PlacesError(400, 'invalid_search');
  const v = value as Record<string, unknown>;
  if (typeof v.segment !== 'string' || typeof v.location !== 'string') throw new PlacesError(400, 'invalid_search');
  const segment = v.segment.trim(), location = v.location.trim();
  if (segment.length < 2 || segment.length > 100 || location.length < 2 || location.length > 150 ||
      (v.pageToken != null && (typeof v.pageToken !== 'string' || v.pageToken.length > 4096))) throw new PlacesError(400, 'invalid_search');
  return { textQuery: `${segment} em ${location}`, ...(v.pageToken ? { pageToken: v.pageToken as string } : {}) };
}
export async function searchPlaces(input: ReturnType<typeof searchInput>, key: string, fetcher: typeof fetch = fetch) {
  const response = await fetcher('https://places.googleapis.com/v1/places:searchText', {
    method: 'POST', signal: AbortSignal.timeout(12000), headers: {
      'Content-Type': 'application/json', 'X-Goog-Api-Key': key,
      'X-Goog-FieldMask': 'places.id,places.displayName,places.formattedAddress,places.internationalPhoneNumber,places.websiteUri,places.rating,places.userRatingCount,places.googleMapsUri,places.attributions,nextPageToken',
    }, body: JSON.stringify({ ...input, languageCode: 'pt-BR', regionCode: 'BR', pageSize: 20 }),
  });
  if (!response.ok) throw new PlacesError(response.status === 429 ? 429 : 502, response.status === 429 ? 'google_quota' : 'google_unavailable');
  const value = await response.json();
  if (!value || typeof value !== 'object' || (value.places != null && !Array.isArray(value.places))) throw new PlacesError(502, 'google_invalid_response');
  const safeUrl = (s: unknown) => typeof s === 'string' && /^https?:\/\//i.test(s) ? s : null;
  return { nextPageToken: typeof value.nextPageToken === 'string' ? value.nextPageToken : null,
    places: (value.places ?? []).filter((p: Record<string, unknown>) => p && typeof p === 'object' && typeof p.id === 'string' && /^[a-zA-Z0-9_-]{1,255}$/.test(p.id)).slice(0,20).map((p: Record<string, any>) => ({
      id: p.id, name: typeof p.displayName?.text === 'string' ? p.displayName.text : 'Empresa',
      address: typeof p.formattedAddress === 'string' ? p.formattedAddress : '',
      phone: typeof p.internationalPhoneNumber === 'string' ? p.internationalPhoneNumber : '',
      website: safeUrl(p.websiteUri), maps: safeUrl(p.googleMapsUri),
      rating: typeof p.rating === 'number' ? p.rating : null,
      ratingCount: typeof p.userRatingCount === 'number' ? p.userRatingCount : null,
      attributions: Array.isArray(p.attributions) ? p.attributions.map((a: Record<string,unknown>) => ({
        provider: typeof a.provider === 'string' ? a.provider : '', uri: safeUrl(a.providerUri),
      })) : [],
    })) };
}
