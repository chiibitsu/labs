// Stand-ins so the lesson touches no database and no live page.
// The fake answers in the same shape the real Supabase client does: { error }.

export type Entry = { title?: string; human_minutes?: number; source?: string };

export const inputs = [
  { label: "1. pasted text is not valid JSON", pasted: '{"title": "Wrote the proposal", ', reloadWorks: true },
  { label: "2. reload fails after saving", pasted: '{"title": "Wrote the proposal", "human_minutes": 90}', reloadWorks: false },
  { label: "3. success", pasted: '{"title": "Wrote the proposal", "human_minutes": 90}', reloadWorks: true },
];

export const fakeSupabase = (reloadWorks: boolean) => ({
  rpc: async (_name: string, args: { p_entry: unknown }) => {
    console.log(`  step: save -> ${JSON.stringify(args.p_entry)}`);
    return { error: null as Error | null };
  },
  loadRows: async () => {
    console.log("  step: reload");
    return { error: reloadWorks ? null : new Error("Failed to fetch") };
  },
});

export type FakeSupabase = ReturnType<typeof fakeSupabase>;
