import { useEffect, useState } from "react";
import { api } from "../lib/api";
import type { CampaignBuildResult, Artifact } from "../lib/api";

export default function Builder() {
  const [stageKey, setStageKey] = useState("Testing123!");
  const [stageUrl, setStageUrl] = useState("");
  const [c2Host, setC2Host] = useState("");
  const [c2Port, setC2Port] = useState("4445");
  const [c2Channel, setC2Channel] = useState("smb");
  const [kasturi, setKasturi] = useState("");
  const [result, setResult] = useState<CampaignBuildResult | null>(null);
  const [artifacts, setArtifacts] = useState<Artifact[]>([]);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    api.listArtifacts().then((r) => setArtifacts(r.artifacts)).catch(() => {});
  }, [result]);

  const build = async () => {
    setBusy(true);
    setError("");
    setResult(null);
    try {
      const r = await api.buildCampaign({
        stage_key: stageKey,
        stage_url: stageUrl || undefined,
        c2_host: c2Host,
        c2_port: c2Port ? Number(c2Port) : undefined,
        c2_channel: c2Channel,
        kasturi_server: kasturi || undefined,
      });
      setResult(r);
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div>
      <h2 style={styles.h2}>Campaign Builder</h2>
      <p style={styles.hint}>
        Encrypt the pre-built implant, host stage-2, and emit a delivery wrapper — all in the
        browser, no command line. Requires <code style={styles.code}>implant.exe</code> to be
        pre-built (see docs).
      </p>

      <div style={styles.form}>
        <label style={styles.label}>
          Stage key (XOR)
          <input style={styles.input} value={stageKey} onChange={(e) => setStageKey(e.target.value)} />
        </label>
        <label style={styles.label}>
          Stage URL (optional — defaults to Jebat-hosted)
          <input style={styles.input} value={stageUrl} onChange={(e) => setStageUrl(e.target.value)} placeholder="http://host:8000/implant.enc" />
        </label>
        <label style={styles.label}>
          C2 host
          <input style={styles.input} value={c2Host} onChange={(e) => setC2Host(e.target.value)} placeholder="10.0.0.1" />
        </label>
        <div style={styles.row}>
          <label style={styles.label}>
            C2 port
            <input style={styles.input} value={c2Port} onChange={(e) => setC2Port(e.target.value)} />
          </label>
          <label style={styles.label}>
            C2 channel
            <select style={styles.input} value={c2Channel} onChange={(e) => setC2Channel(e.target.value)}>
              <option value="smb">smb</option>
              <option value="https">https</option>
              <option value="dns">dns</option>
            </select>
          </label>
        </div>
        <label style={styles.label}>
          Kasturi server (optional)
          <input style={styles.input} value={kasturi} onChange={(e) => setKasturi(e.target.value)} placeholder="http://127.0.0.1:8080" />
        </label>

        <button style={styles.button} onClick={build} disabled={busy || !c2Host}>
          {busy ? "Building..." : "Build Campaign"}
        </button>
      </div>

      {error && <p style={styles.error}>{error}</p>}

      {result && (
        <div style={styles.result}>
          <h3 style={styles.h3}>Build result</h3>
          <table style={styles.table}>
            <tbody>
              <tr><td style={styles.k}>Implant</td><td style={styles.v}>{result.implant} ({result.implant_size} bytes)</td></tr>
              <tr><td style={styles.k}>Encrypted</td><td style={styles.v}>{result.encrypted} ({result.encrypted_size} bytes)</td></tr>
              <tr><td style={styles.k}>Stage URL</td><td style={styles.v}>{result.stage_url}</td></tr>
              <tr><td style={styles.k}>Stager</td><td style={styles.v}>{result.stager_available ? "available" : "not built (see docs)"}</td></tr>
              <tr><td style={styles.k}>Wrapper</td><td style={styles.v}>{result.wrapper || "—"}</td></tr>
              <tr><td style={styles.k}>C2</td><td style={styles.v}>{result.c2.channel}://{result.c2.host}:{result.c2.port}</td></tr>
            </tbody>
          </table>
        </div>
      )}

      <h3 style={styles.h3}>Artifacts</h3>
      {artifacts.length === 0 ? (
        <p style={styles.empty}>No artifacts yet — build a campaign first.</p>
      ) : (
        <table style={styles.table}>
          <thead>
            <tr>
              <th style={styles.th}>Filename</th>
              <th style={styles.th}>Size</th>
              <th style={styles.th}>Download</th>
            </tr>
          </thead>
          <tbody>
            {artifacts.map((a) => (
              <tr key={a.filename}>
                <td style={styles.td}>{a.filename}</td>
                <td style={styles.td}>{a.size}</td>
                <td style={styles.td}>
                  <a style={styles.link} href={`/payloads/${a.filename}`} download>
                    download
                  </a>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  );
}

const styles: Record<string, React.CSSProperties> = {
  h2: { color: "#0f0", margin: "0 0 8px", fontSize: 18 },
  h3: { color: "#0f0", margin: "24px 0 12px", fontSize: 15 },
  hint: { color: "#666", fontSize: 12, margin: "0 0 16px", maxWidth: 640, lineHeight: 1.6 },
  code: { color: "#0f0", background: "#111", padding: "1px 5px", borderRadius: 3 },
  form: { display: "flex", flexDirection: "column", gap: 12, maxWidth: 480 },
  row: { display: "flex", gap: 12 },
  label: { display: "flex", flexDirection: "column", gap: 4, color: "#888", fontSize: 12, flex: 1 },
  input: {
    background: "#111",
    border: "1px solid #222",
    color: "#e0e0e0",
    padding: "8px 10px",
    borderRadius: 4,
    fontSize: 13,
    fontFamily: "'JetBrains Mono', 'Fira Code', monospace",
  },
  button: {
    background: "#0f0",
    color: "#000",
    border: "none",
    padding: "10px 16px",
    borderRadius: 4,
    cursor: "pointer",
    fontWeight: 700,
    fontSize: 13,
    marginTop: 4,
  },
  error: { color: "#f44", fontSize: 13, marginTop: 12 },
  result: { marginTop: 8 },
  table: { width: "100%", borderCollapse: "collapse", fontSize: 13, maxWidth: 640 },
  th: {
    textAlign: "left",
    color: "#666",
    padding: "8px 10px",
    borderBottom: "1px solid #222",
    fontSize: 11,
    textTransform: "uppercase" as const,
  },
  td: { padding: "8px 10px", borderBottom: "1px solid #1a1a1a", color: "#bbb" },
  k: { padding: "8px 10px", borderBottom: "1px solid #1a1a1a", color: "#666", whiteSpace: "nowrap" as const },
  v: { padding: "8px 10px", borderBottom: "1px solid #1a1a1a", color: "#0f0" },
  link: { color: "#08f", textDecoration: "none" },
  empty: { color: "#666", fontSize: 13 },
};
