import datetime
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time
import unittest
import urllib.error
import urllib.parse
import urllib.request


PROJECT = Path(__file__).resolve().parents[1]


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=15)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=5)


class LoggingTests(unittest.TestCase):
    def setUp(self):
        self.alloy = shutil.which(os.environ.get("ALLOY_BIN", "alloy"))
        self.victorialogs = shutil.which(os.environ.get("VICTORIALOGS_BIN", "victoria-logs-prod"))
        if not self.alloy or not self.victorialogs:
            self.fail("Set ALLOY_BIN and VICTORIALOGS_BIN to the pinned release binaries.")
        directory = tempfile.TemporaryDirectory(prefix="lke-logging-test-")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.url = f"http://127.0.0.1:{free_port()}"
        self.start(
            [
                self.victorialogs,
                f"-httpListenAddr={self.url.removeprefix('http://')}",
                f"-storageDataPath={self.root / 'data'}",
                "-retentionPeriod=7d",
                "-http.shutdownDelay=0s",
            ],
            "victorialogs",
            self.url + "/health",
        )

    def start(self, args, name, health_url):
        log_path = self.root / f"{name}.log"
        log = log_path.open("a")
        self.addCleanup(log.close)
        process = subprocess.Popen(args, stdout=log, stderr=log)
        self.addCleanup(stop, process)
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            if process.poll() is not None:
                self.fail(f"{name} exited:\n{log_path.read_text()}")
            try:
                with urllib.request.urlopen(health_url, timeout=1) as response:
                    if response.status == 200:
                        return process
            except (urllib.error.URLError, TimeoutError):
                time.sleep(0.1)
        self.fail(f"{name} was not ready:\n{log_path.read_text()}")

    def render_config(self):
        return (PROJECT / "templates/alloy.alloy.tftpl").read_text().replace(
            "${cluster_label}", json.dumps("test-cluster")
        ).replace(
            "${push_url}", json.dumps(self.url + "/insert/loki/api/v1/push")
        )

    def query(self, expression):
        params = urllib.parse.urlencode({"query": expression})
        with urllib.request.urlopen(self.url + "/select/logsql/query?" + params, timeout=5) as response:
            return [json.loads(line) for line in response.read().decode().splitlines()]

    def dashboard_query(self, panel):
        dashboard = json.loads((PROJECT / "dashboards/cluster-logs.json").read_text())
        expression = dashboard["panels"][panel]["targets"][0]["expr"]
        for variable in dashboard["templating"]["list"]:
            expression = expression.replace(
                "${" + variable["name"] + ":doublequote}", json.dumps(variable["current"]["value"])
            )
        return expression

    def wait_for_logs(self, expression, count):
        deadline = time.monotonic() + 20
        records = []
        while time.monotonic() < deadline:
            records = self.query(expression)
            if len(records) == count:
                return records
            time.sleep(0.2)
        self.fail(f"Expected {count} logs for {expression!r}; got {records!r}")

    def test_full_alloy_configuration(self):
        config = self.root / "config.alloy"
        config.write_text(self.render_config())
        subprocess.run([self.alloy, "validate", str(config)], check=True, capture_output=True, text=True)

    def test_cri_streams_partial_lines_and_restart_positions(self):
        log_file = self.root / "0.log"
        timestamp = datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z")
        log_file.write_text(
            f"{timestamp} stdout F stdout-token\n"
            f"{timestamp} stderr P partial-\n"
            f"{timestamp} stderr F stderr-token\n"
        )
        # Substitute file discovery only; exercise the production reader and processing pipeline.
        pipeline = self.render_config().split('loki.source.file "pod_logs"', 1)[1]
        config = self.root / "pipeline.alloy"
        config.write_text(
            'local.file_match "pod_logs" {\n'
            '  path_targets = [{'
            f'__path__ = {json.dumps(str(log_file))}, namespace = "test", '
            'pod = "test-pod", container = "test-container", node = "test-node"}]\n'
            '  sync_period = "1s"\n'
            '}\n'
            'loki.source.file "pod_logs"' + pipeline
        )
        args = [
            self.alloy, "run", str(config),
            f"--storage.path={self.root / 'positions'}",
            "--disable-reporting",
        ]

        def start_collector(name):
            address = f"127.0.0.1:{free_port()}"
            return self.start(
                args + [f"--server.http.listen-addr={address}"],
                name,
                f"http://{address}/-/ready",
            )

        collector = start_collector("alloy-first")
        records = self.wait_for_logs('namespace:="test"', 2)
        self.assertEqual(
            {(row["_msg"], row["stream"]) for row in records},
            {("stdout-token", "stdout"), ("partial-stderr-token", "stderr")},
        )
        for row in records:
            self.assertEqual(row["cluster"], "test-cluster")
            self.assertEqual(row["container"], "test-container")
            self.assertNotIn("filename", row)
        stop(collector)
        start_collector("alloy-restarted")
        with log_file.open("a") as log:
            log.write(f"{timestamp} stdout F after-restart-token\n")
        self.wait_for_logs('namespace:="test"', 3)
        time.sleep(2)
        self.assertEqual(len(self.query('namespace:="test"')), 3)

        self.assertEqual(len(self.query(self.dashboard_query(0))), 3)
        expression = self.dashboard_query(1)
        stats = self.query(expression)
        self.assertEqual({row["stream"]: int(row["entries"]) for row in stats}, {"stdout": 2, "stderr": 1})
        params = urllib.parse.urlencode({
            "query": expression,
            "start": time.time() - 60,
            "end": time.time() + 1,
            "step": "1m",
        })
        with urllib.request.urlopen(self.url + "/select/logsql/stats_query_range?" + params, timeout=5) as response:
            result = json.load(response)
        self.assertEqual(result["status"], "success")
        self.assertEqual(
            {series["metric"]["stream"] for series in result["data"]["result"]},
            {"stdout", "stderr"},
        )

    def test_seven_day_ingestion_window(self):
        now = datetime.datetime.now(datetime.timezone.utc)
        payload = {"streams": [{
            "stream": {"namespace": "retention-test"},
            "values": [
                [str(int((now - datetime.timedelta(days=6)).timestamp() * 1_000_000_000)), "within-retention"],
                [str(int((now - datetime.timedelta(days=8)).timestamp() * 1_000_000_000)), "expired"],
            ],
        }]}
        request = urllib.request.Request(
            self.url + "/insert/loki/api/v1/push",
            data=json.dumps(payload).encode(),
            headers={"Content-Type": "application/json"},
        )
        with urllib.request.urlopen(request, timeout=5):
            pass
        records = self.wait_for_logs('namespace:="retention-test"', 1)
        self.assertEqual(records[0]["_msg"], "within-retention")


if __name__ == "__main__":
    unittest.main()
