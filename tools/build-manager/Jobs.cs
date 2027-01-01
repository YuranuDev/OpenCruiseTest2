using System.Runtime.InteropServices;
using System.Text.Json.Nodes;

namespace OpenCruise.BuildManager;

/// <summary>動いている仕事(ビルド・USB・公開)。同時に 1 つだけ。画面は Snapshot() を 1 秒ごとに読む。</summary>
public sealed class Jobs
{
    public sealed class Step { public string Id = ""; public string Text = ""; public string State = "wait"; }   // wait / run / done / fail

    private readonly Lock _gate = new();
    private readonly List<string> _log = [];
    private readonly List<Step> _steps = [];
    private int _dropped;                       // 捨てたログの行数(画面の続きの番号を合わせるため)
    private string _kind = "", _title = "", _now = "", _error = "";
    private double _done, _total;
    private DateTimeOffset _started, _ended;
    private JsonNode? _result;
    private CancellationTokenSource? _cancel;
    private int _number;

    public bool Running { get { lock (_gate) return _cancel is not null; } }

    public CancellationToken Token { get { lock (_gate) return _cancel?.Token ?? CancellationToken.None; } }

    public object Snapshot(int from)
    {
        lock (_gate)
        {
            var skip = Math.Clamp(from - _dropped, 0, _log.Count);
            return new
            {
                number = _number, kind = _kind, title = _title, running = _cancel is not null, now = _now, done = _done, total = _total, error = _error, result = _result,
                seconds = _number == 0 ? 0 : (int)((_cancel is null ? _ended : DateTimeOffset.Now) - _started).TotalSeconds,
                steps = _steps.Select(s => new { id = s.Id, text = s.Text, state = s.State }),
                log = _log.Skip(skip).ToArray(), next = _dropped + _log.Count,
            };
        }
    }

    /// <summary>仕事を始める。steps は (id, 名前)。work は画面を待たせずに裏で動く。</summary>
    public void Start(string kind, string title, (string Id, string Text)[] steps, Func<Task<JsonNode?>> work)
    {
        lock (_gate)
        {
            if (_cancel is not null) throw new Problem($"「{_title}」がまだ動いています");
            _cancel = new CancellationTokenSource();
            _number++;
            (_kind, _title, _now, _error, _done, _total, _result) = (kind, title, "", "", 0, 0, null);
            _started = DateTimeOffset.Now;
            _dropped += _log.Count;
            _log.Clear();
            _steps.Clear();
            _steps.AddRange(steps.Select(s => new Step { Id = s.Id, Text = s.Text }));
        }
        _ = Task.Run(async () =>
        {
            using var awake = new StayAwake();
            try
            {
                var result = await work();
                lock (_gate) { _result = result; foreach (var s in _steps) if (s.State == "run") s.State = "done"; }
            }
            catch (Exception e)
            {
                var stopped = Token.IsCancellationRequested;
                lock (_gate)
                {
                    _error = stopped ? "止めました" + (kind == "build" ? "(次のビルドは、続きから始まります)" : "") : e is Problem ? e.Message : Explain(e);
                    foreach (var s in _steps) if (s.State == "run") s.State = "fail";
                }
                if (e is not Problem && !stopped) Log(e.ToString());
            }
            finally
            {
                lock (_gate) { _ended = DateTimeOffset.Now; _now = ""; _cancel.Dispose(); _cancel = null; }
            }
        });
    }

    private static string Explain(Exception e) => e switch
    {
        UnauthorizedAccessException => "書き込む権限がありません: " + e.Message,
        IOException => "ファイルの読み書きに失敗しました: " + e.Message,
        HttpRequestException => "通信に失敗しました: " + e.Message,
        _ => e.Message,
    };

    /// <summary>次の段階へ。前の段階は終わったことにする。</summary>
    public void Enter(string id, string? text = null)
    {
        lock (_gate)
        {
            var step = _steps.Find(s => s.Id == id);
            if (step is null) _steps.Add(step = new Step { Id = id, Text = text ?? id });
            if (step.State == "run") return;
            foreach (var s in _steps) if (s.State == "run") s.State = "done";
            step.State = "run";
            (_done, _total, _now) = (0, 0, "");
        }
        Log("■ " + (text ?? id));
    }

    public void Progress(double done, double total, string now = "")
    {
        lock (_gate) (_done, _total, _now) = (done, total, now);
    }

    public void Log(string line)
    {
        lock (_gate)
        {
            _log.Add(line.Length > 600 ? line[..600] + "…" : line);
            if (_log.Count <= 4000) return;
            _log.RemoveRange(0, 1000);
            _dropped += 1000;
        }
    }

    public void Cancel() { lock (_gate) _cancel?.Cancel(); }

    /// <summary>仕事の間、Windows をスリープさせない(画面は消えてよい)。</summary>
    private sealed class StayAwake : IDisposable
    {
        private readonly ManualResetEventSlim _end = new();

        public StayAwake()
        {
            if (!OperatingSystem.IsWindows()) return;
            // この設定はスレッドにつくので、仕事の間だけ生きているスレッドで行う
            new Thread(() =>
            {
                SetThreadExecutionState(0x80000001);     // ES_CONTINUOUS | ES_SYSTEM_REQUIRED
                _end.Wait();
                SetThreadExecutionState(0x80000000);
            }) { IsBackground = true }.Start();
        }

        public void Dispose() => _end.Set();

        [DllImport("kernel32.dll")]
        private static extern uint SetThreadExecutionState(uint flags);
    }
}
