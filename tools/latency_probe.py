#!/usr/bin/env python3
"""latency_probe.py - measure round-trip latency/jitter to a device (e.g. the ESP32)
and tell whether the delays are PERIODIC.

Why periodicity: the usual causes of tens-of-ms jitter on a hotspot have different fingerprints.
  * radio time-slicing between two channels (rtw89 MCC) and power-save wake-ups repeat with the
    beacon interval (~100 ms / 102.4 ms), so delays pile up at the same phase of every cycle;
  * interference, congestion or a weak signal are random: no repeating period.

Usage (pure Python 3 standard library):
  tools/latency_probe.py 10.42.0.2                 # ICMP echo, 5 ms interval, 20 s
  tools/latency_probe.py 10.42.0.2 --udp 7777      # UDP echo (the device must echo packets back)
  tools/latency_probe.py 10.42.0.2 -i 2 -d 60 --csv run.csv
  tools/latency_probe.py --selftest                # verify the analysis on a simulated link

ICMP uses an unprivileged "ping" socket (needs net.ipv4.ping_group_range to include your group,
the default on Ubuntu/Zorin) and falls back to a raw socket when run as root. A device that
answers ping but not your UDP port is fine: ICMP shows the same radio scheduling effects.
"""
import argparse
import csv
import math
import os
import select
import socket
import struct
import sys
import threading
import time


# ----------------------------------------------------------------------- transports

def icmp_checksum(data):
    if len(data) % 2:
        data += b"\0"
    s = sum(struct.unpack("!%dH" % (len(data) // 2), data))
    s = (s >> 16) + (s & 0xFFFF)
    s += s >> 16
    return ~s & 0xFFFF


class IcmpTransport:
    name = "icmp"

    def __init__(self, host):
        self.host = host
        self.ident = os.getpid() & 0xFFFF
        try:
            self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_ICMP)
            self.raw = False
        except PermissionError:
            self.sock = socket.socket(socket.AF_INET, socket.SOCK_RAW, socket.IPPROTO_ICMP)
            self.raw = True
        self.sock.connect((host, 0))

    def send(self, seq):
        hdr = struct.pack("!BBHHH", 8, 0, 0, self.ident, seq & 0xFFFF)
        payload = struct.pack("!d", time.perf_counter()) + b"x" * 24
        cs = icmp_checksum(hdr + payload)
        self.sock.send(struct.pack("!BBHHH", 8, 0, cs, self.ident, seq & 0xFFFF) + payload)

    def recv_seq(self, timeout):
        r, _, _ = select.select([self.sock], [], [], timeout)
        if not r:
            return None
        data = self.sock.recv(2048)
        if self.raw:
            data = data[(data[0] & 0x0F) * 4:]      # strip the IP header
        if len(data) < 8 or data[0] != 0:            # not an echo reply
            return -1
        _, _, _, ident, seq = struct.unpack("!BBHHH", data[:8])
        if self.raw and ident != self.ident:
            return -1
        return seq

    def close(self):
        self.sock.close()


class UdpTransport:
    name = "udp"

    def __init__(self, host, port):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.connect((host, port))

    def send(self, seq):
        self.sock.send(struct.pack("!I", seq & 0xFFFFFFFF) + b"x" * 28)

    def recv_seq(self, timeout):
        r, _, _ = select.select([self.sock], [], [], timeout)
        if not r:
            return None
        data = self.sock.recv(2048)
        if len(data) < 4:
            return -1
        return struct.unpack("!I", data[:4])[0]

    def close(self):
        self.sock.close()


# ------------------------------------------------------------------------- probing

def run_probe(tr, interval, duration, timeout=1.0):
    """Send one probe every `interval` s for `duration` s. Returns [(send_time_s, rtt_ms|None)]."""
    n = int(duration / interval)
    sent = [None] * n
    rtt = [None] * n
    done = threading.Event()

    def receiver():
        while not done.is_set():
            seq = tr.recv_seq(0.05)
            t = time.perf_counter()
            if seq is None or seq < 0:
                continue
            idx = seq if tr.name == "udp" else seq
            if 0 <= idx < n and sent[idx] is not None and rtt[idx] is None:
                rtt[idx] = (t - sent[idx]) * 1000.0

    th = threading.Thread(target=receiver, daemon=True)
    th.start()
    t0 = time.perf_counter()
    for i in range(n):
        target = t0 + i * interval
        while True:
            left = target - time.perf_counter()
            if left <= 0:
                break
            time.sleep(left - 0.0005 if left > 0.001 else 0)
        sent[i] = time.perf_counter()
        tr.send(i)
    time.sleep(timeout)
    done.set()
    th.join(1)
    return [(sent[i] - t0, rtt[i]) for i in range(n)]


# -------------------------------------------------------------------------- analysis

def percentile(sorted_vals, p):
    if not sorted_vals:
        return float("nan")
    k = (len(sorted_vals) - 1) * p / 100.0
    lo, hi = int(math.floor(k)), int(math.ceil(k))
    return sorted_vals[lo] + (sorted_vals[hi] - sorted_vals[lo]) * (k - lo)


def summarize(samples):
    vals = [r for _, r in samples if r is not None]
    lost = len(samples) - len(vals)
    s = sorted(vals)
    out = {"sent": len(samples), "recv": len(vals), "loss_pct": 100.0 * lost / max(1, len(samples))}
    if not vals:
        return out
    mean = sum(vals) / len(vals)
    out.update(
        min=s[0], mean=mean, p50=percentile(s, 50), p95=percentile(s, 95), p99=percentile(s, 99), max=s[-1],
        stdev=math.sqrt(sum((v - mean) ** 2 for v in vals) / len(vals)),
        jitter=sum(abs(a - b) for a, b in zip(vals, vals[1:])) / max(1, len(vals) - 1),
    )
    return out


def histogram(vals, edges=(2, 5, 10, 20, 40, 80)):
    counts = [0] * (len(edges) + 1)
    for v in vals:
        for i, e in enumerate(edges):
            if v < e:
                counts[i] += 1
                break
        else:
            counts[-1] += 1
    labels = ["<%g" % edges[0]] + ["%g-%g" % (a, b) for a, b in zip(edges, edges[1:])] + [">=%g" % edges[-1]]
    return list(zip(labels, counts))


def fold_eta2(points, period, bins=16):
    """Share of RTT variance explained by the phase within `period` (0 = none, 1 = all)."""
    sums = [0.0] * bins
    cnt = [0] * bins
    total = 0.0
    n = len(points)
    mean = sum(r for _, r in points) / n
    for t, r in points:
        b = int((t % period) / period * bins) % bins
        sums[b] += r
        cnt[b] += 1
        total += (r - mean) ** 2
    if total <= 0:
        return 0.0, [0.0] * bins
    between = sum(c * ((s / c) - mean) ** 2 for s, c in zip(sums, cnt) if c)
    return between / total, [(s / c if c else 0.0) for s, c in zip(sums, cnt)]


def find_period(samples, interval, min_ms=20.0, max_ms=400.0):
    """Dominant repeat period of the RTT series, from its autocorrelation. Returns
    (period_ms, correlation) or None. The grid step is `interval`, so resolution is coarse; the
    caller refines it with a fold."""
    n = len(samples)
    grid = [None] * n
    for t, r in samples:
        k = int(round(t / interval))
        if 0 <= k < n and r is not None:
            grid[k] = r
    known = [g for g in grid if g is not None]
    if len(known) < 50:
        return None
    mean = sum(known) / len(known)
    x = [(g - mean) if g is not None else 0.0 for g in grid]
    var = sum(v * v for v in x)
    if var <= 0:
        return None
    lo = max(2, int(min_ms / 1000.0 / interval))
    hi = min(n // 3, int(max_ms / 1000.0 / interval))
    ac = {}
    for lag in range(1, hi + 2):
        ac[lag] = sum(x[i] * x[i + lag] for i in range(n - lag)) / var * (n / (n - lag))
    best = None
    for lag in range(lo, hi + 1):
        if ac[lag] >= ac[lag - 1] and ac[lag] >= ac.get(lag + 1, -1) and (best is None or ac[lag] > ac[best]):
            best = lag
    if best is None:
        return None
    return best * interval * 1000.0, ac[best]


def refine_period(points, period_ms):
    """Fine search around the autocorrelation estimate, also trying ~102.4 ms (1 beacon = 100 TU)."""
    def search(center):
        best = (0.0, center)
        cs = [center]
        for c in (102.4, 100.0):
            if abs(c - center) / center < 0.08 and c not in cs:
                cs.append(c)
        for c in cs:
            steps = int(c * 0.04 / 0.02)
            for k in range(-steps, steps + 1):
                p = c + k * 0.02
                eta, _ = fold_eta2(points, p / 1000.0)
                if eta > best[0]:
                    best = (eta, p)
        return best

    top = search(period_ms)
    # A pattern that repeats every P also repeats every 2P, 3P...: prefer the shortest period that
    # explains almost as much as the best one.
    for div in (3, 2):
        if period_ms / div >= 20.0:
            eta, p = search(period_ms / div)
            if eta >= 0.85 * top[0]:
                return p, eta
    return top[1], top[0]


def verdict(summary, per):
    lines = []
    if summary["recv"] == 0:
        return ["No replies. Check the address, firewall, and that the device answers ping (or echoes UDP)."]
    if summary["loss_pct"] > 2:
        lines.append("Loss %.1f%%: weak signal, interference or the device dropping probes." % summary["loss_pct"])
    if summary["p99"] - summary["p50"] < 5:
        lines.append("Latency is steady (p99 - p50 < 5 ms). The link is fine; look at the sender/application.")
        return lines
    if per:
        p, eta = per
        near_beacon = abs(p - 102.4) < 4 or abs(p - 100.0) < 4
        if eta >= 0.25:
            lines.append("Delays repeat every ~%.1f ms (explains %.0f%% of the variance)." % (p, eta * 100))
            if near_beacon:
                lines.append("That is one beacon interval. Typical causes: the radio time-slicing between two"
                             " channels (rtw89 MCC / P2P NoA), or the device waking only at beacons (power save).")
                lines.append("Test: `hotspotctl up --solo` (one channel). Jitter gone => it was channel time-slicing."
                             " Still there => device power save / DTIM (see README, Performance).")
            else:
                lines.append("Not a beacon multiple: look for a periodic task on the PC or the device"
                             " (scan, USB/cpu spike, logging, Wi-Fi roaming).")
        else:
            lines.append("No clear repeating period (explains %.0f%%): the jitter looks random, which points to"
                         " interference, channel congestion or a weak signal. Run `hotspotctl diag`." % (eta * 100))
    return lines


def report(samples, interval, tr_name, host):
    sm = summarize(samples)
    print("target %s  transport %s  interval %.1f ms  probes %d" % (host, tr_name, interval * 1000, sm["sent"]))
    if sm["recv"] == 0:
        for l in verdict(sm, None):
            print(l)
        return sm
    print("loss %.1f%%   rtt ms: min %.2f  mean %.2f  p50 %.2f  p95 %.2f  p99 %.2f  max %.2f"
          % (sm["loss_pct"], sm["min"], sm["mean"], sm["p50"], sm["p95"], sm["p99"], sm["max"]))
    print("jitter (mean |delta|) %.2f ms   stdev %.2f ms" % (sm["jitter"], sm["stdev"]))
    vals = [r for _, r in samples if r is not None]
    tot = len(vals)
    print("distribution:")
    for label, c in histogram(vals):
        print("  %-6s %5.1f%%  %s" % (label, 100.0 * c / tot, "#" * int(60.0 * c / tot)))
    per = None
    points = [(t, r) for t, r in samples if r is not None]
    cand = find_period(samples, interval)
    if cand and sm["p99"] - sm["p50"] >= 5:
        p, eta = refine_period(points, cand[0])
        per = (p, eta)
        _, prof = fold_eta2(points, p / 1000.0)
        print("phase profile over one %.1f ms cycle (mean rtt per 1/16 of the cycle):" % p)
        top = max(prof) or 1.0
        for i, v in enumerate(prof):
            print("  %5.1f ms  %6.2f ms  %s" % (p * i / 16, v, "#" * int(40 * v / top)))
    print()
    for l in verdict(sm, per):
        print("=> " + l)
    return sm


# ---------------------------------------------------------------------------- selftest

def _echo_server(sock, stop, mode):
    """Loopback UDP echo with injected behaviour. mode: 'clean', 'periodic' (the 'radio' is away
    for 40 ms out of every 102.4 ms, so replies are held until it returns) or 'random'."""
    import random
    cycle, away = 0.1024, 0.040
    base = time.time()
    rng = random.Random(1)
    while not stop.is_set():
        r, _, _ = select.select([sock], [], [], 0.05)
        if not r:
            continue
        data, addr = sock.recvfrom(2048)
        if mode == "periodic":
            ph = (time.time() - base) % cycle
            if ph < away:
                time.sleep(away - ph)
        elif mode == "random" and rng.random() < 0.1:
            time.sleep(rng.uniform(0.01, 0.04))
        sock.sendto(data, addr)


def selftest():
    ok = True
    for mode, want_periodic in (("clean", False), ("periodic", True), ("random", False)):
        srv = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        srv.bind(("127.0.0.1", 0))
        port = srv.getsockname()[1]
        stop = threading.Event()
        th = threading.Thread(target=_echo_server, args=(srv, stop, mode), daemon=True)
        th.start()
        tr = UdpTransport("127.0.0.1", port)
        interval = 0.004
        samples = run_probe(tr, interval, 12.0, timeout=0.5)
        tr.close(); stop.set(); th.join(1); srv.close()
        sm = summarize(samples)
        points = [(t, r) for t, r in samples if r is not None]
        per = None
        if sm.get("recv", 0) > 50 and sm["p99"] - sm["p50"] >= 5:
            cand = find_period(samples, interval)
            if cand:
                per = refine_period(points, cand[0])
        periodic = per is not None and per[1] >= 0.25
        good = (periodic == want_periodic)
        if want_periodic and periodic:
            good = abs(per[0] - 102.4) < 2.0
        print("selftest %-8s p50 %.2f  p99 %.2f  period %s  -> %s" % (
            mode, sm.get("p50", float("nan")), sm.get("p99", float("nan")),
            ("%.1f ms (eta2 %.2f)" % per) if per else "none", "ok" if good else "WRONG"))
        ok &= good
    print("selftest", "passed" if ok else "FAILED")
    return 0 if ok else 1


# ------------------------------------------------------------------------------- main

def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0],
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("host", nargs="?", help="IP address of the device")
    ap.add_argument("--udp", type=int, metavar="PORT", help="UDP echo mode on PORT (default: ICMP echo)")
    ap.add_argument("-i", "--interval", type=float, default=5.0, help="ms between probes (default 5)")
    ap.add_argument("-d", "--duration", type=float, default=20.0, help="seconds (default 20)")
    ap.add_argument("--csv", metavar="FILE", help="write raw samples (t_ms, rtt_ms) to FILE")
    ap.add_argument("--selftest", action="store_true", help="check the analysis on a simulated link")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if not a.host:
        ap.error("host is required")
    if a.interval < 1.0:
        ap.error("interval below 1 ms is not reliable from Python")
    try:
        tr = UdpTransport(a.host, a.udp) if a.udp else IcmpTransport(a.host)
    except PermissionError:
        print("ICMP sockets need root or net.ipv4.ping_group_range; run with sudo or use --udp PORT.", file=sys.stderr)
        return 2
    samples = run_probe(tr, a.interval / 1000.0, a.duration)
    tr.close()
    if a.csv:
        with open(a.csv, "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["t_ms", "rtt_ms"])
            for t, r in samples:
                w.writerow(["%.3f" % (t * 1000), "" if r is None else "%.3f" % r])
    report(samples, a.interval / 1000.0, tr.name, a.host)
    return 0


if __name__ == "__main__":
    sys.exit(main())
