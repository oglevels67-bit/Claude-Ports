import { useState } from 'react';
import { Play, RotateCcw, Copy, Check } from 'lucide-react';

interface EngineLine {
  uci: string;
  score: number;
  depth: number;
  pv: string[];
}

interface SearchApiResponse {
  ok: boolean;
  engine?: string;
  opening?: string | null;
  lines?: EngineLine[];
  depth?: number;
  selDepth?: number;
  nodes?: number;
  elapsedMs?: number;
  nps?: number;
  inCheck?: boolean;
  error?: string;
}

const PRESETS = [
  {
    label: 'Starting Position',
    fen: 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
  },
  {
    label: 'Italian Middlegame',
    fen: 'r2q1rk1/ppp2ppp/2n1bn2/2b1p3/2B1P3/2NP1N2/PPP2PPP/R1BQ1RK1 w - - 0 8',
  },
  {
    label: 'Fried Liver Attack',
    fen: 'r1bqkb1r/ppp2ppp/2n5/3np1N1/2B5/8/PPPP1PPP/RNBQK2R w KQkq - 0 6',
  },
];

const STYLES = [
  'Normal',
  'Aggressive',
  'Defensive',
  'Passive',
  'Tal',
  'Petrosian',
  'Fischer',
  'Kasparov',
  'Karpov',
  'Carlsen',
  'Capablanca',
  'Morphy',
  'Alien',
];

function formatEval(score: number): string {
  if (Math.abs(score) > 29000) {
    const plies = Math.max(1, 30000 - Math.abs(score));
    const moves = Math.ceil(plies / 2);
    return `${score > 0 ? '+M' : '-M'}${moves}`;
  }
  const pawns = score / 100;
  return `${pawns >= 0 ? '+' : ''}${pawns.toFixed(2)}`;
}

export default function App() {
  const [fen, setFen] = useState(PRESETS[1].fen);
  const [timeLimitMs, setTimeLimitMs] = useState(380);
  const [multiPV, setMultiPV] = useState(3);
  const [style, setStyle] = useState('Normal');
  const [engineBackend, setEngineBackend] = useState<'chesscom' | 'turbo'>('chesscom');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [result, setResult] = useState<SearchApiResponse | null>(null);
  const [copiedUrl, setCopiedUrl] = useState(false);

  const endpointBase = typeof window !== 'undefined' ? window.location.origin : 'https://claudechessroblox.onrender.com';

  async function runSearch() {
    setLoading(true);
    setError(null);
    try {
      const resp = await fetch('/api/search', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ fen, timeLimitMs, multiPV, style, engine: engineBackend }),
      });
      const data: SearchApiResponse = await resp.json();
      if (!resp.ok || !data.ok) {
        setError(data.error || 'Search failed.');
        setResult(null);
      } else {
        setResult(data);
      }
    } catch {
      setError('Unable to reach local engine server.');
    } finally {
      setLoading(false);
    }
  }

  async function resetHash() {
    setError(null);
    try {
      await fetch('/api/reset', { method: 'POST' });
    } catch {
      setError('Failed to clear transposition table.');
    }
  }

  async function copyEndpoint() {
    try {
      await navigator.clipboard.writeText(endpointBase);
      setCopiedUrl(true);
      setTimeout(() => setCopiedUrl(false), 1800);
    } catch {
      setCopiedUrl(false);
    }
  }

  return (
    <div className="min-h-screen bg-slate-950 text-slate-100">
      <header className="border-b border-slate-800 bg-slate-950">
        <div className="mx-auto flex max-w-6xl items-center justify-between gap-8 px-6 py-4">
          <a href="#top" className="text-lg font-semibold tracking-tight text-slate-100 whitespace-nowrap shrink-0">
            Claude Chess Remote Engine
          </a>

          <nav className="hidden md:flex items-center gap-6 text-sm font-medium text-slate-400">
            <a href="#render-setup" className="hover:text-slate-100 transition-colors whitespace-nowrap shrink-0">
              Render Setup
            </a>
            <a href="#engine-tester" className="hover:text-slate-100 transition-colors whitespace-nowrap shrink-0">
              Engine Tester
            </a>
            <a href="#api-reference" className="hover:text-slate-100 transition-colors whitespace-nowrap shrink-0">
              API Schema
            </a>
          </nav>

          <div className="shrink-0">
            <button
              type="button"
              onClick={runSearch}
              disabled={loading}
              className="inline-flex items-center gap-2 rounded-lg bg-emerald-600 px-4 py-2 text-sm font-medium text-white hover:bg-emerald-500 disabled:opacity-60 transition-colors whitespace-nowrap shrink-0"
            >
              <Play className="h-3.5 w-3.5" />
              {loading ? 'Searching...' : 'Run Search'}
            </button>
          </div>
        </div>
      </header>

      <main id="top" className="mx-auto max-w-6xl px-6 py-10 space-y-12">
        <section className="space-y-4">
          <p className="text-xs font-medium text-slate-400">
            Claude-For-Chess.com (Claude 7.0) · 1,610-Position Opening Book · Render Ready
          </p>
          <h1 className="max-w-3xl text-3xl font-semibold tracking-tight text-slate-50 text-balance sm:text-4xl">
            Remote chess compute for Roblox without client frame stutter
          </h1>
          <p className="max-w-2xl text-base leading-relaxed text-slate-300">
            Powered by the Claude-For-Chess.com engine and opening book, wrapped in a Node Express API ready for Render. Export this workspace to GitHub, deploy on Render, and paste the live URL into your Roblox Settings panel.
          </p>
          <div className="flex flex-wrap items-center gap-3 pt-2">
            <div className="flex items-center gap-2 rounded-lg border border-slate-800 bg-slate-900 px-3 py-2 font-mono text-xs text-slate-200">
              <span>{endpointBase}</span>
              <button
                type="button"
                onClick={copyEndpoint}
                className="inline-flex items-center gap-1 rounded px-2 py-1 text-slate-300 hover:bg-slate-800 hover:text-white transition-colors whitespace-nowrap shrink-0"
              >
                {copiedUrl ? <Check className="h-3.5 w-3.5 text-emerald-400" /> : <Copy className="h-3.5 w-3.5" />}
                <span>{copiedUrl ? 'Copied' : 'Copy'}</span>
              </button>
            </div>
          </div>
        </section>

        <section id="render-setup" className="space-y-4 border-t border-slate-800 pt-8">
          <div className="space-y-1">
            <h2 className="text-xl font-semibold text-slate-100">01. Render Web Service Configuration</h2>
            <p className="text-sm text-slate-400">
              Save this AI Studio workspace to GitHub, connect that repo in Render, and fill in these exact fields.
            </p>
          </div>

          <div className="overflow-hidden rounded-lg border border-slate-800 bg-slate-900">
            <table className="w-full text-left text-sm">
              <thead className="border-b border-slate-800 text-xs font-medium text-slate-400">
                <tr>
                  <th className="px-4 py-3">Setting</th>
                  <th className="px-4 py-3">Required Value</th>
                  <th className="px-4 py-3">Notes</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-800">
                <tr>
                  <td className="px-4 py-3 font-medium text-slate-200">Name</td>
                  <td className="px-4 py-3 font-mono text-emerald-400">claudechessroblox</td>
                  <td className="px-4 py-3 text-slate-400">Lowercase and hyphens only; Render appends .onrender.com</td>
                </tr>
                <tr>
                  <td className="px-4 py-3 font-medium text-slate-200">Language</td>
                  <td className="px-4 py-3 font-mono text-slate-200">Node</td>
                  <td className="px-4 py-3 text-slate-400">Uses Node 22+ native TypeScript support</td>
                </tr>
                <tr>
                  <td className="px-4 py-3 font-medium text-slate-200">Build Command</td>
                  <td className="px-4 py-3 font-mono text-slate-200">npm install &amp;&amp; npm run build</td>
                  <td className="px-4 py-3 text-slate-400">Avoid yarn unless a yarn.lock file is committed</td>
                </tr>
                <tr>
                  <td className="px-4 py-3 font-medium text-slate-200">Start Command</td>
                  <td className="px-4 py-3 font-mono text-slate-200">npm start</td>
                  <td className="px-4 py-3 text-slate-400">Runs node server.ts bound to process.env.PORT</td>
                </tr>
                <tr>
                  <td className="px-4 py-3 font-medium text-slate-200">Health Check Path</td>
                  <td className="px-4 py-3 font-mono text-slate-200">/health</td>
                  <td className="px-4 py-3 text-slate-400">Free tier sleeps after 15m idle; 0.1 CPU is slower than local PC</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <section id="engine-tester" className="space-y-6 border-t border-slate-800 pt-8">
          <div className="flex flex-wrap items-center justify-between gap-4">
            <div className="space-y-1">
              <h2 className="text-xl font-semibold text-slate-100">02. Live Engine Endpoint Tester</h2>
              <p className="text-sm text-slate-400">
                Benchmark search depth, nodes per second, opening detection, and MultiPV output against /api/search.
              </p>
            </div>
            <div className="flex items-center gap-2">
              {PRESETS.map((preset) => (
                <button
                  key={preset.label}
                  type="button"
                  onClick={() => setFen(preset.fen)}
                  className={`rounded-md px-3 py-1.5 text-xs font-medium transition-colors whitespace-nowrap shrink-0 ${
                    fen === preset.fen
                      ? 'bg-slate-800 text-white'
                      : 'text-slate-400 hover:bg-slate-900 hover:text-slate-200'
                  }`}
                >
                  {preset.label}
                </button>
              ))}
            </div>
          </div>

          <div className="grid gap-4 rounded-lg border border-slate-800 bg-slate-900 p-5 lg:grid-cols-12">
            <div className="lg:col-span-4 space-y-2">
              <label htmlFor="fen-input" className="block text-xs font-medium text-slate-400">
                FEN Position
              </label>
              <input
                id="fen-input"
                type="text"
                value={fen}
                onChange={(e) => setFen(e.target.value)}
                className="w-full rounded-md border border-slate-700 bg-slate-950 px-3 py-2 font-mono text-xs text-slate-100 focus:border-emerald-500 focus:outline-none"
              />
            </div>

            <div className="lg:col-span-2 space-y-2">
              <label htmlFor="engine-select" className="block text-xs font-medium text-slate-400">
                Engine
              </label>
              <select
                id="engine-select"
                value={engineBackend}
                onChange={(e) => setEngineBackend(e.target.value as 'chesscom' | 'turbo')}
                className="w-full rounded-md border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100 focus:border-emerald-500 focus:outline-none"
              >
                <option value="chesscom">Claude-For-Chess.com</option>
                <option value="turbo">Turbo V8 Typed</option>
              </select>
            </div>

            <div className="lg:col-span-2 space-y-2">
              <label htmlFor="time-select" className="block text-xs font-medium text-slate-400">
                Time Limit
              </label>
              <select
                id="time-select"
                value={timeLimitMs}
                onChange={(e) => setTimeLimitMs(Number(e.target.value))}
                className="w-full rounded-md border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100 focus:border-emerald-500 focus:outline-none"
              >
                <option value={150}>150 ms (Bullet)</option>
                <option value={380}>380 ms (Instant)</option>
                <option value={1000}>1000 ms (Blitz)</option>
                <option value={2500}>2500 ms (Deep)</option>
              </select>
            </div>

            <div className="lg:col-span-2 space-y-2">
              <label htmlFor="multipv-select" className="block text-xs font-medium text-slate-400">
                Lines (MultiPV)
              </label>
              <select
                id="multipv-select"
                value={multiPV}
                onChange={(e) => setMultiPV(Number(e.target.value))}
                className="w-full rounded-md border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100 focus:border-emerald-500 focus:outline-none"
              >
                <option value={1}>1 Line</option>
                <option value={2}>2 Lines</option>
                <option value={3}>3 Lines</option>
              </select>
            </div>

            <div className="lg:col-span-2 space-y-2">
              <label htmlFor="style-select" className="block text-xs font-medium text-slate-400">
                Style
              </label>
              <select
                id="style-select"
                value={style}
                onChange={(e) => setStyle(e.target.value)}
                className="w-full rounded-md border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100 focus:border-emerald-500 focus:outline-none"
              >
                {STYLES.map((s) => (
                  <option key={s} value={s}>
                    {s}
                  </option>
                ))}
              </select>
            </div>

            <div className="lg:col-span-12 flex flex-wrap items-center justify-between gap-4 border-t border-slate-800 pt-4">
              <div className="flex flex-wrap items-center gap-4 text-xs text-slate-400 font-mono tabular-nums">
                <span>Engine: {result?.engine ?? (engineBackend === 'chesscom' ? 'Claude-For-Chess.com' : 'Turbo V8 Typed')}</span>
                <span>Depth: {result?.depth ?? '--'}</span>
                <span>SelDepth: {result?.selDepth ?? '--'}</span>
                <span>Nodes: {result?.nodes !== undefined ? result.nodes.toLocaleString() : '--'}</span>
                <span>NPS: {result?.nps !== undefined ? result.nps.toLocaleString() : '--'}</span>
                <span>Elapsed: {result?.elapsedMs !== undefined ? `${result.elapsedMs} ms` : '--'}</span>
                {result?.opening ? <span className="text-emerald-400">Book: {result.opening}</span> : null}
              </div>
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={resetHash}
                  className="inline-flex items-center gap-1.5 rounded-md border border-slate-700 px-3 py-2 text-xs font-medium text-slate-300 hover:bg-slate-800 transition-colors whitespace-nowrap shrink-0"
                >
                  <RotateCcw className="h-3.5 w-3.5" />
                  Clear TT
                </button>
                <button
                  type="button"
                  onClick={runSearch}
                  disabled={loading}
                  className="inline-flex items-center gap-1.5 rounded-md bg-emerald-600 px-4 py-2 text-xs font-medium text-white hover:bg-emerald-500 disabled:opacity-60 transition-colors whitespace-nowrap shrink-0"
                >
                  <Play className="h-3.5 w-3.5" />
                  {loading ? 'Searching...' : 'Search FEN'}
                </button>
              </div>
            </div>
          </div>

          {error && (
            <div className="rounded-lg border border-red-900/70 bg-red-950/40 px-4 py-3 text-sm text-red-200">
              {error}
            </div>
          )}

          <div className="overflow-hidden rounded-lg border border-slate-800 bg-slate-900">
            <table className="w-full text-left text-sm">
              <thead className="border-b border-slate-800 text-xs font-medium text-slate-400">
                <tr>
                  <th className="px-4 py-3">#</th>
                  <th className="px-4 py-3">Best Move</th>
                  <th className="px-4 py-3">Eval</th>
                  <th className="px-4 py-3">Depth</th>
                  <th className="px-4 py-3">Principal Variation</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-800 font-mono text-xs tabular-nums">
                {result?.lines && result.lines.length > 0 ? (
                  result.lines.map((line, i) => (
                    <tr key={line.uci} className="hover:bg-slate-800/40">
                      <td className="px-4 py-3 text-slate-400">{i + 1}</td>
                      <td className="px-4 py-3 font-semibold text-emerald-400">{line.uci}</td>
                      <td className="px-4 py-3 text-slate-100">{formatEval(line.score)}</td>
                      <td className="px-4 py-3 text-slate-300">{line.depth}</td>
                      <td className="px-4 py-3 text-slate-300">{line.pv.join(' ')}</td>
                    </tr>
                  ))
                ) : (
                  <tr>
                    <td colSpan={5} className="px-4 py-6 text-center font-sans text-sm text-slate-400">
                      {loading ? 'Searching position...' : 'Click Search FEN to inspect candidate moves and NPS.'}
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </section>

        <section id="api-reference" className="space-y-4 border-t border-slate-800 pt-8">
          <h2 className="text-xl font-semibold text-slate-100">03. Roblox HTTP Bridge Contract</h2>
          <p className="text-sm text-slate-400">
            In the script Settings tab, paste your deployed HTTPS URL into Remote URL and enable Remote Engine. The script sends POST /api/search for foreground moves and falls back to the local Luau engine automatically if unreachable.
          </p>
          <pre className="overflow-x-auto rounded-lg border border-slate-800 bg-slate-900 p-4 font-mono text-xs leading-relaxed text-slate-200">
{`POST ${endpointBase}/api/search
Content-Type: application/json

{
  "fen": "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
  "timeLimitMs": 380,
  "maxDepth": 24,
  "multiPV": 3,
  "style": "Normal"
}`}
          </pre>
        </section>
      </main>
    </div>
  );
}
