import Foundation

struct PM2QuickMetadata {
    var branch: String = ""
    var port: String = ""
    var logBytes: Int64 = 0
}

struct ProjectBackgroundDetails {
    var storageBytes: Int64 = 0
    var childCount: Int = 0
    var branch: String = ""
    var remote: String = ""
}

extension SSHSession {
    func fetchHealth() async throws -> ServerHealth {
        let script = #"""
        set +e
        hostname=$(hostname 2>/dev/null || echo unknown)
        os_name=$(cat /etc/os-release 2>/dev/null | grep PRETTY_NAME | cut -d= -f2 | tr -d '"' || uname -s)
        kernel=$(uname -r 2>/dev/null || echo unknown)
        arch=$(uname -m 2>/dev/null || echo unknown)

        # Cache public IP in /tmp/.stt_ip to avoid repeated slow curl requests
        if [ -s /tmp/.stt_ip ]; then
          public_ip=$(cat /tmp/.stt_ip 2>/dev/null)
        else
          public_ip=$(curl -s --connect-timeout 1.5 https://api.ipify.org 2>/dev/null || echo "—")
          if [ -n "$public_ip" ] && [ "$public_ip" != "—" ]; then
            echo "$public_ip" > /tmp/.stt_ip 2>/dev/null || true
          fi
        fi

        # Cache static hardware and cloud specs in /tmp/.stt_hw for fast 1-second ticks
        if [ -s /tmp/.stt_hw ]; then
          . /tmp/.stt_hw 2>/dev/null
        else
          cpu_cores=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null || nproc --all 2>/dev/null || echo 1)
          cpu_model=$(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2 | sed -e 's/^[ \t]*//' || uname -p 2>/dev/null || echo "—")
          dmi_prod=$(cat /sys/class/dmi/id/product_name 2>/dev/null || echo "")
          dmi_vendor=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo "")
          virt=$(systemd-detect-virt 2>/dev/null || echo "")
          if [ -z "$virt" ] || [ "$virt" = "none" ]; then
            if [ -d /proc/xen ]; then virt="xen"; elif grep -qi "hypervisor" /proc/cpuinfo 2>/dev/null; then virt="hypervisor"; else virt="bare-metal"; fi
          fi
          cloud="Custom / Dedicated"
          if echo "$dmi_vendor $dmi_prod" | grep -qi "amazon"; then cloud="Amazon Web Services (AWS)"
          elif echo "$dmi_vendor $dmi_prod" | grep -qi "google"; then cloud="Google Cloud (GCP)"
          elif echo "$dmi_vendor $dmi_prod" | grep -qi "digitalocean"; then cloud="DigitalOcean"
          elif echo "$dmi_vendor $dmi_prod" | grep -qi "microsoft"; then cloud="Microsoft Azure"
          elif echo "$dmi_vendor $dmi_prod" | grep -qi "hetzner"; then cloud="Hetzner Cloud"
          elif echo "$dmi_vendor $dmi_prod" | grep -qi "linode\|akamai"; then cloud="Akamai / Linode"
          elif echo "$dmi_vendor $dmi_prod" | grep -qi "ovh"; then cloud="OVHcloud"
          elif echo "$dmi_vendor $dmi_prod" | grep -qi "oracle"; then cloud="Oracle Cloud (OCI)"; fi

          printf 'cpu_cores="%s"\ncpu_model="%s"\ndmi_prod="%s"\ndmi_vendor="%s"\nvirt="%s"\ncloud="%s"\n' \
            "$cpu_cores" "$cpu_model" "$dmi_prod" "$dmi_vendor" "$virt" "$cloud" > /tmp/.stt_hw 2>/dev/null || true
        fi

        cpu_mhz=$(grep -m1 'cpu MHz' /proc/cpuinfo 2>/dev/null | cut -d: -f2 | sed -e 's/^[ \t]*//' | cut -d. -f1 || echo "")

        # Instant CPU calculation with 0.1s delta sample
        if [ -r /proc/stat ]; then
          read -r _ u1 n1 s1 i1 w1 irq1 sirq1 st1 rest1 < /proc/stat
          idle1=$((i1 + w1))
          tot1=$((u1 + n1 + s1 + i1 + w1 + irq1 + sirq1 + st1))
          sleep 0.1
          read -r _ u2 n2 s2 i2 w2 irq2 sirq2 st2 rest2 < /proc/stat
          idle2=$((i2 + w2))
          tot2=$((u2 + n2 + s2 + i2 + w2 + irq2 + sirq2 + st2))
          dt=$((tot2 - tot1))
          di=$((idle2 - idle1))
          dw=$((w2 - w1))
          dst=$((st2 - st1))
          if [ "$dt" -gt 0 ]; then
            cpu=$(awk -v dt="$dt" -v di="$di" 'BEGIN { printf "%.1f", (1 - di / dt) * 100 }')
            iowait=$(awk -v dt="$dt" -v dw="$dw" 'BEGIN { printf "%.1f", (dw / dt) * 100 }')
            steal=$(awk -v dt="$dt" -v dst="$dst" 'BEGIN { printf "%.1f", (dst / dt) * 100 }')
          else
            cpu=0; iowait=0; steal=0
          fi
        else
          cpu=0; iowait=0; steal=0
        fi

        ram_tot_kb=0; ram_avail_kb=0; ram_free_kb=0; ram_buf_cache_kb=0
        swap_tot_kb=0; swap_free_kb=0; swap_used_kb=0; swap_pct=0
        if [ -r /proc/meminfo ]; then
          mt=$(awk '/MemTotal:/ {print $2}' /proc/meminfo)
          ma=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)
          mf=$(awk '/MemFree:/ {print $2}' /proc/meminfo)
          mb=$(awk '/Buffers:/ {print $2}' /proc/meminfo)
          mc=$(awk '/^Cached:/ {print $2}' /proc/meminfo)
          ms=$(awk '/SReclaimable:/ {print $2}' /proc/meminfo)
          ram_tot_kb=${mt:-0}
          ram_avail_kb=${ma:-0}
          ram_free_kb=${mf:-0}
          ram_buf_cache_kb=$(( ${mb:-0} + ${mc:-0} + ${ms:-0} ))
          if [ "$ram_tot_kb" -gt 0 ]; then
            ram=$(awk -v t="$ram_tot_kb" -v a="$ram_avail_kb" 'BEGIN { printf "%.1f", ((t-a)/t)*100 }')
          else
            ram=0
          fi
          st=$(awk '/SwapTotal:/ {print $2}' /proc/meminfo)
          sf=$(awk '/SwapFree:/ {print $2}' /proc/meminfo)
          swap_tot_kb=${st:-0}
          swap_free_kb=${sf:-0}
          swap_used_kb=$(( swap_tot_kb - swap_free_kb ))
          if [ "$swap_tot_kb" -gt 0 ]; then
            swap_pct=$(awk -v t="$swap_tot_kb" -v u="$swap_used_kb" 'BEGIN { printf "%.1f", (u/t)*100 }')
          else
            swap_pct=0
          fi
        else
          ram=0
        fi
        disk=$(df -P / 2>/dev/null | awk 'NR==2 { gsub("%","",$5); print $5 }')
        disk=${disk:-0}
        if [ -r /proc/uptime ]; then
          us=$(awk '{print int($1)}' /proc/uptime)
          d=$((us/86400)); h=$(((us%86400)/3600)); m=$(((us%3600)/60))
          if [ "$d" -gt 0 ]; then uptime="${d}d ${h}h ${m}m"
          elif [ "$h" -gt 0 ]; then uptime="${h}h ${m}m"
          else uptime="${m}m"; fi
        else
          uptime=$(uptime 2>/dev/null | sed 's/.*up //;s/,.*//')
        fi
        if [ -r /proc/loadavg ]; then
          read -r l1 l5 l15 rest < /proc/loadavg
        else
          l1=0; l5=0; l15=0
        fi
        conn=0
        if [ -r /proc/net/snmp ]; then
          conn=$(awk '/^Tcp:/{if(h){print $v; exit} for(i=1;i<=NF;i++) if($i=="CurrEstab"){h=1; v=i}}' /proc/net/snmp)
          conn=${conn:-0}
        fi

        # Listening ports (cache for 10s to avoid repeated ss calls)
        if [ -s /tmp/.stt_ports ] && [ $(($(date +%s) - $(stat -c %Y /tmp/.stt_ports 2>/dev/null || stat -f %m /tmp/.stt_ports 2>/dev/null || echo 0))) -lt 10 ]; then
          ports=$(cat /tmp/.stt_ports 2>/dev/null)
        else
          ports=$(ss -tulpn 2>/dev/null | awk 'NR>1 {print $5}' | sed -E 's/.*://' | sort -n -u | tr '\n' ',' | sed 's/,$//')
          if [ -z "$ports" ]; then
            ports=$(netstat -tulpn 2>/dev/null | awk 'NR>2 {print $4}' | sed -E 's/.*://' | sort -n -u | tr '\n' ',' | sed 's/,$//')
          fi
          echo "$ports" > /tmp/.stt_ports 2>/dev/null || true
        fi

        # Daemon statuses
        nginx_st=$(pgrep nginx >/dev/null && echo 1 || echo 0)
        mongo_st=$( (pgrep mongod >/dev/null || docker ps --format '{{.Image}}' 2>/dev/null | grep -qi mongo) && echo 1 || echo 0)
        docker_st=$(pgrep dockerd >/dev/null && echo 1 || echo 0)
        pm2_st=$( (pgrep -f "[p]m2" >/dev/null || pgrep -f "[P]M2" >/dev/null || which pm2 >/dev/null 2>&1) && echo 1 || echo 0)
        ufw_st=$(ufw status 2>/dev/null | grep -qi "active" && echo 1 || echo 0)
        redis_st=$( (pgrep -i valkey >/dev/null || pgrep -i redis >/dev/null || ss -tulpn 2>/dev/null | grep -q ":6379 ") && echo 1 || echo 0)

        printf 'HOST=%s\nCPU=%s\nRAM=%s\nDISK=%s\nUPTIME=%s\nLOAD=%s %s %s\nCONN=%s\nOS=%s\nKERNEL=%s\nARCH=%s\nIP=%s\nPORTS=%s\nNGINX=%s\nMONGO=%s\nDOCKER=%s\nPM2=%s\nUFW=%s\nREDIS=%s\nCORES=%s\nCPU_MODEL=%s\nCPU_MHZ=%s\nIOWAIT=%s\nSTEAL=%s\nRAM_TOT_KB=%s\nRAM_AVAIL_KB=%s\nRAM_FREE_KB=%s\nRAM_BUF_CACHE_KB=%s\nSWAP_TOT_KB=%s\nSWAP_USED_KB=%s\nSWAP_FREE_KB=%s\nSWAP_PCT=%s\nSERVER_TYPE=%s\nSERVER_VENDOR=%s\nVIRT=%s\nCLOUD=%s\n' \
          "$hostname" "$cpu" "$ram" "$disk" "$uptime" "$l1" "$l5" "$l15" "$conn" "$os_name" "$kernel" "$arch" "$public_ip" "$ports" "$nginx_st" "$mongo_st" "$docker_st" "$pm2_st" "$ufw_st" "$redis_st" "$cpu_cores" "$cpu_model" "$cpu_mhz" "$iowait" "$steal" "$ram_tot_kb" "$ram_avail_kb" "$ram_free_kb" "$ram_buf_cache_kb" "$swap_tot_kb" "$swap_used_kb" "$swap_free_kb" "$swap_pct" "$dmi_prod" "$dmi_vendor" "$virt" "$cloud"
        """#
        let out = try await exec(script, timeout: 14)
        return Self.parseHealth(out)
    }

    private func pm2ListCommandSnippet() -> String {
        let orig = sshUser.replacingOccurrences(of: "'", with: "'\\''")
        return """
        list_pm2() {
          export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"
          [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
          [ -s "$HOME/.profile" ] && . "$HOME/.profile" >/dev/null 2>&1
          command -v pm2 >/dev/null 2>&1 || return 1
          pm2 jlist
        }
        OUT=$(list_pm2)
        if ! echo "$OUT" | grep -q '^\\['; then
          if [ "$(id -u)" = 0 ] && [ -n '\(orig)' ] && [ '\(orig)' != root ]; then
            OUT=$(su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; command -v pm2 >/dev/null && pm2 jlist')
          fi
        fi
        """
    }

    func fetchPM2Fast() async throws -> [PM2Process] {
        let script = """
        set +e
        \(pm2ListCommandSnippet())
        if echo "$OUT" | grep -q '^\\['; then
          echo "$OUT"
          exit 0
        fi
        echo "ERR=${OUT:-pm2 not found in PATH}"
        exit 1
        """
        let result = await execAllowFail(script, timeout: 15)
        let combined = result.stdout + "\n" + result.stderr
        if combined.contains("ERR=") && !combined.contains("[") {
            let msg = combined.split(separator: "\n").first(where: { $0.hasPrefix("ERR=") }).map { String($0.dropFirst(4)) }
            throw RemoteError.failed(msg ?? "PM2 is not installed or not in PATH")
        }
        let parsed = Self.parsePM2(result.stdout)
        if parsed.isEmpty, result.status != 0 {
            throw RemoteError.failed("PM2 is not installed or not in PATH")
        }
        return parsed
    }

    func fetchPM2QuickMetadata() async -> (byId: [Int: PM2QuickMetadata], byName: [String: PM2QuickMetadata]) {
        let script = """
        set +e
        \(pm2ListCommandSnippet())
        if ! echo "$OUT" | grep -q '^\\['; then
          exit 0
        fi
        SOCK_OUT=$( (ss -tlpn 2>/dev/null || netstat -tlpn 2>/dev/null || lsof -iTCP -sTCP:LISTEN -P -n 2>/dev/null) || true )
        printf '%s\\n___SOCK_SPLIT___\\n%s' "$OUT" "$SOCK_OUT" | python3 - << 'PY' 2>/dev/null || true
        import sys, json, os, subprocess, re

        raw_in = sys.stdin.read()
        parts = raw_in.split("\\n___SOCK_SPLIT___\\n", 1)
        j_raw = parts[0] if parts else "[]"
        sock_out = parts[1] if len(parts) > 1 else ""

        try:
            procs = json.loads(j_raw)
        except Exception:
            procs = []

        if not procs:
            sys.exit(0)

        pid_listening = {}
        system_listening_ports = set()
        for line in sock_out.splitlines():
            pids = [int(x) for x in re.findall(r'pid=(\\d+)', line)]
            if not pids and 'LISTEN' in line:
                toks = line.split()
                if len(toks) >= 2 and toks[1].isdigit():
                    pids.append(int(toks[1]))
                for t in toks:
                    if '/' in t:
                        first = t.split('/')[0]
                        if first.isdigit():
                            pids.append(int(first))
            for m in re.finditer(r':(\\d+)(?:\\s+|\\*|$)', line):
                pt = int(m.group(1))
                if 0 < pt < 65536:
                    system_listening_ports.add(pt)
                    for p_id in pids:
                        pid_listening.setdefault(p_id, set()).add(pt)

        # Fallback to /proc/net/tcp only if ss/netstat/lsof did not expose any PID->port mappings
        if not pid_listening:
            inode_to_port = {}
            for net_file in ('/proc/net/tcp', '/proc/net/tcp6'):
                if os.path.isfile(net_file):
                    try:
                        with open(net_file, 'r') as f:
                            for line in f.readlines()[1:]:
                                ps = line.split()
                                if len(ps) >= 10 and ps[3] == '0A':
                                    local_addr = ps[1]
                                    colon = local_addr.find(':')
                                    if colon != -1:
                                        try:
                                            pt = int(local_addr[colon+1:], 16)
                                            ino = ps[9]
                                            if 0 < pt < 65536:
                                                inode_to_port[ino] = pt
                                                system_listening_ports.add(pt)
                                        except Exception:
                                            pass
                    except Exception:
                        pass
            if inode_to_port:
                try:
                    for p_str in os.listdir('/proc'):
                        if p_str.isdigit():
                            fd_dir = f'/proc/{p_str}/fd'
                            if os.path.isdir(fd_dir):
                                try:
                                    p_id = int(p_str)
                                    for fd in os.listdir(fd_dir):
                                        try:
                                            tgt = os.readlink(os.path.join(fd_dir, fd))
                                            if tgt.startswith('socket:['):
                                                ino = tgt[8:-1]
                                                if ino in inode_to_port:
                                                    pid_listening.setdefault(p_id, set()).add(inode_to_port[ino])
                                        except Exception:
                                            pass
                                except Exception:
                                    pass
                except Exception:
                    pass

        ppid_map = {}
        pid_cwd = {}
        pid_cmd = {}
        listening_pids = set(pid_listening.keys())

        try:
            for p_str in os.listdir('/proc'):
                if p_str.isdigit():
                    p_id = int(p_str)
                    try:
                        with open(f'/proc/{p_str}/stat', 'r') as f:
                            c = f.read()
                            rp = c.rfind(')')
                            if rp != -1:
                                ppid = int(c[rp+2:].split()[1])
                                ppid_map.setdefault(ppid, []).append(p_id)
                    except Exception:
                        pass
                    if p_id in listening_pids:
                        try:
                            pid_cwd[p_id] = os.readlink(f'/proc/{p_str}/cwd')
                        except Exception:
                            pass
                        try:
                            with open(f'/proc/{p_str}/cmdline', 'rb') as f:
                                pid_cmd[p_id] = f.read().replace(b'\\x00', b' ').decode('utf-8', errors='ignore')
                        except Exception:
                            pass
        except Exception:
            pass

        def extract_arg_ports(args_val):
            res = set()
            if not args_val: return res
            if isinstance(args_val, str):
                for val in re.findall(r'(?:-p|--port)[=\\s]+(\\d+)', args_val):
                    if 0 < int(val) < 65536: res.add(int(val))
            elif isinstance(args_val, list):
                for i, a in enumerate(args_val):
                    if a in ('-p', '--port') and i + 1 < len(args_val):
                        v = str(args_val[i + 1]).strip()
                        if v.isdigit() and 0 < int(v) < 65536: res.add(int(v))
                    elif isinstance(a, str) and a.startswith(('-p=', '--port=')):
                        v = a.split('=', 1)[1].strip()
                        if v.isdigit() and 0 < int(v) < 65536: res.add(int(v))
            return res

        def fast_branch(cwd):
            if not cwd: return ""
            head_path = os.path.join(cwd, ".git", "HEAD")
            if os.path.isfile(head_path):
                try:
                    txt = open(head_path, "r", errors="ignore").read().strip()
                    if txt.startswith("ref: refs/heads/"):
                        return txt[16:]
                    if txt.startswith("ref: "):
                        return txt[5:]
                except Exception:
                    pass
            if os.path.exists(os.path.join(cwd, ".git")):
                try:
                    br = subprocess.check_output(["git", "-C", cwd, "rev-parse", "--abbrev-ref", "HEAD"], stderr=subprocess.DEVNULL, timeout=2, text=True).strip()
                    if br in ("HEAD", "origin") or br.startswith("(HEAD"):
                        try:
                            return subprocess.check_output(["git", "-C", cwd, "describe", "--tags", "--exact-match"], stderr=subprocess.DEVNULL, timeout=2, text=True).strip()
                        except Exception:
                            return subprocess.check_output(["git", "-C", cwd, "rev-parse", "--short", "HEAD"], stderr=subprocess.DEVNULL, timeout=2, text=True).strip()
                    return br
                except Exception:
                    pass
            return ""

        branch_cache = {}
        for p in procs:
            name = p.get("name") or ""
            pm_id = p.get("pm_id")
            if pm_id is None:
                pm_id = (p.get("pm2_env") or {}).get("pm_id", 0)
            root_pid = p.get("pid") or 0
            pm2_env = p.get("pm2_env") or {}
            cwd = pm2_env.get("pm_cwd") or ""

            if cwd not in branch_cache:
                branch_cache[cwd] = fast_branch(cwd)
            branch = branch_cache[cwd]

            ports = set()
            if root_pid > 0:
                desc = {root_pid}
                queue = [root_pid]
                while queue:
                    curr = queue.pop(0)
                    for ch in ppid_map.get(curr, []):
                        if ch not in desc:
                            desc.add(ch)
                            queue.append(ch)
                for d in desc:
                    for pt in pid_listening.get(d, []):
                        ports.add(pt)

            if cwd and os.path.isdir(cwd):
                real_cwd = os.path.realpath(cwd)
                for p_id, p_cwd in pid_cwd.items():
                    if p_cwd == cwd or p_cwd == real_cwd or p_cwd.startswith(real_cwd + "/"):
                        cmd = pid_cmd.get(p_id, "").lower()
                        if any(x in cmd for x in ("node", "next", "npm", "yarn", "pnpm", "bun", "python", "server")):
                            for pt in pid_listening.get(p_id, []):
                                ports.add(pt)

            ports.update(extract_arg_ports(pm2_env.get("args")))
            ports.update(extract_arg_ports(pm2_env.get("node_args")))

            env_dict = pm2_env.get("env") or {}
            for env_src in (env_dict, pm2_env):
                for k in ("PORT", "port", "NEXT_PUBLIC_PORT"):
                    val = env_src.get(k)
                    if val is not None and str(val).strip().isdigit():
                        v = int(str(val).strip())
                        if 0 < v < 65536: ports.add(v)

            if not ports and cwd and os.path.isdir(cwd):
                for ef in (".env.production", ".env.local", ".env", ".env.development"):
                    ep = os.path.join(cwd, ef)
                    if os.path.isfile(ep):
                        try:
                            with open(ep, "r", errors="ignore") as f:
                                for line in f:
                                    line = line.strip()
                                    if line.startswith(("PORT=", "NEXT_PUBLIC_PORT=")):
                                        val = line.split("=", 1)[1].strip().strip('"').strip("'")
                                        if val.isdigit() and 0 < int(val) < 65536:
                                            ports.add(int(val))
                                            break
                        except Exception:
                            pass
                        if ports: break

            if not ports and cwd and os.path.isdir(cwd):
                pkg_p = os.path.join(cwd, "package.json")
                if os.path.isfile(pkg_p):
                    try:
                        pkg_data = json.load(open(pkg_p, "r", errors="ignore"))
                        scripts = pkg_data.get("scripts") or {}
                        for sc in ("start", "dev"):
                            cmd_str = scripts.get(sc) or ""
                            for val in re.findall(r'(?:-p|--port)[=\\s]+(\\d+)', cmd_str):
                                if 0 < int(val) < 65536: ports.add(int(val))
                            for val in re.findall(r'PORT=(\\d+)', cmd_str):
                                if 0 < int(val) < 65536: ports.add(int(val))
                        deps = {}
                        deps.update(pkg_data.get("dependencies") or {})
                        deps.update(pkg_data.get("devDependencies") or {})
                        if not ports and "next" in deps and 3000 in system_listening_ports:
                            ports.add(3000)
                    except Exception:
                        pass

            out_log = pm2_env.get("pm_out_log_path") or ""
            err_log = pm2_env.get("pm_err_log_path") or ""
            log_bytes = 0
            for lp in (out_log, err_log):
                if lp and os.path.isfile(lp):
                    try:
                        log_bytes += os.path.getsize(lp)
                    except Exception:
                        pass

            port_str = ", ".join(str(x) for x in sorted(ports))
            print(f"{pm_id}:::{name}:::{branch}:::{port_str}:::{log_bytes}")
        PY
        """
        let result = await execAllowFail(script, timeout: 15)
        var byId: [Int: PM2QuickMetadata] = [:]
        var byName: [String: PM2QuickMetadata] = [:]
        for line in result.stdout.components(separatedBy: CharacterSet.newlines) {
            let segs = line.components(separatedBy: ":::")
            if segs.count >= 5 {
                let pmId = Int(segs[0].trimmingCharacters(in: .whitespacesAndNewlines))
                let procName = segs[1].trimmingCharacters(in: .whitespacesAndNewlines)
                let br = segs[2].trimmingCharacters(in: .whitespacesAndNewlines)
                let pt = segs[3].trimmingCharacters(in: .whitespacesAndNewlines)
                let logB = Int64(segs[4].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                let meta = PM2QuickMetadata(branch: br, port: pt, logBytes: logB)
                if let pmId { byId[pmId] = meta }
                if !procName.isEmpty { byName[procName] = meta }
            }
        }
        return (byId, byName)
    }

    func fetchPM2Storage(cwds: [String]) async -> [String: Int64] {
        let unique = Array(Set(cwds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        guard !unique.isEmpty,
              let jsonData = try? JSONSerialization.data(withJSONObject: unique, options: []),
              let b64 = String(data: jsonData.base64EncodedData(), encoding: .utf8) else {
            return [:]
        }
        let script = """
        set +e
        python3 - '\(b64)' << 'PY' 2>/dev/null || true
        import sys, json, os, subprocess, base64
        from concurrent.futures import ThreadPoolExecutor

        try:
            cwds = json.loads(base64.b64decode(sys.argv[1]).decode('utf-8'))
        except Exception:
            cwds = []

        def measure(p):
            if not p or not os.path.isdir(p):
                return (p, 0)
            try:
                out = subprocess.check_output(["du", "-sk", os.path.realpath(p)], stderr=subprocess.DEVNULL, timeout=5, text=True)
                return (p, int(out.split()[0]) * 1024)
            except Exception:
                return (p, 0)

        results = {}
        with ThreadPoolExecutor(max_workers=4) as ex:
            for p, sz in ex.map(measure, cwds):
                if sz > 0:
                    results[p] = sz
        print(json.dumps(results))
        PY
        """
        let result = await execAllowFail(script, timeout: 25)
        guard let line = result.stdout.split(separator: "\n").last(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }),
              let data = String(line).data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var out: [String: Int64] = [:]
        for (k, v) in dict {
            if let i64 = v as? Int64 { out[k] = i64 }
            else if let i = v as? Int { out[k] = Int64(i) }
            else if let d = v as? Double { out[k] = Int64(d) }
        }
        return out
    }

    func fetchPM2() async throws -> [PM2Process] {
        var processes = try await fetchPM2Fast()
        let uniqueCwds = Array(Set(processes.map(\.cwd).filter { !$0.isEmpty }))
        async let metaTask = fetchPM2QuickMetadata()
        async let storageTask = fetchPM2Storage(cwds: uniqueCwds)
        let (meta, storage) = await (metaTask, storageTask)

        for i in processes.indices {
            let p = processes[i]
            if let m = meta.byId[p.id] ?? meta.byName[p.name] {
                if !m.branch.isEmpty { processes[i].branch = m.branch }
                if !m.port.isEmpty { processes[i].port = m.port }
                processes[i].logBytes = m.logBytes
            }
            let dirBytes = storage[p.cwd] ?? 0
            processes[i].storageBytes = dirBytes + processes[i].logBytes
        }
        return processes
    }

    func pm2Action(target: String, action: String) async throws -> String {
        let allowed = Set(["start", "stop", "restart", "reload", "delete"])
        guard allowed.contains(action) else { throw RemoteError.failed("Invalid PM2 action") }
        let safe = target.replacingOccurrences(of: "'", with: "'\\''")
        let orig = sshUser.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        run_pm2() {
          export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"
          [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
          command -v pm2 >/dev/null 2>&1 && pm2 \(action) '\(safe)' && return 0
          return 1
        }
        run_pm2 && exit 0
        if [ "$(id -u)" = 0 ] && [ -n '\(orig)' ] && [ '\(orig)' != root ]; then
          su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; pm2 \(action) '\''\(safe)'\'''
          exit $?
        fi
        exit 1
        """
        let result = await execAllowFail(script, timeout: 20)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "PM2 \(action) failed" : output) }
        return output
    }

    func pm2Scale(target: String, instances: String) async throws -> String {
        let safeTarget = target.replacingOccurrences(of: "'", with: "'\\''")
        let safeInst = instances.replacingOccurrences(of: "'", with: "'\\''")
        let orig = sshUser.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        run_pm2() {
          export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"
          [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
          command -v pm2 >/dev/null 2>&1 && pm2 scale '\(safeTarget)' '\(safeInst)' && return 0
          return 1
        }
        run_pm2 && exit 0
        if [ "$(id -u)" = 0 ] && [ -n '\(orig)' ] && [ '\(orig)' != root ]; then
          su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; pm2 scale '\''\(safeTarget)'\'' '\''\(safeInst)'\'''
          exit $?
        fi
        exit 1
        """
        let result = await execAllowFail(script, timeout: 20)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "PM2 scale failed" : output) }
        return output
    }

    func pm2SetMaxMemory(target: String, limit: String) async throws -> String {
        let safeTarget = target.replacingOccurrences(of: "'", with: "'\\''")
        let safeLimit = limit.replacingOccurrences(of: "'", with: "'\\''")
        let orig = sshUser.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        run_pm2() {
          export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"
          [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
          command -v pm2 >/dev/null 2>&1 && pm2 restart '\(safeTarget)' --max-memory-restart '\(safeLimit)' && return 0
          return 1
        }
        run_pm2 && exit 0
        if [ "$(id -u)" = 0 ] && [ -n '\(orig)' ] && [ '\(orig)' != root ]; then
          su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; pm2 restart '\''\(safeTarget)'\'' --max-memory-restart '\''\(safeLimit)'\'''
          exit $?
        fi
        exit 1
        """
        let result = await execAllowFail(script, timeout: 20)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "PM2 set max memory failed" : output) }
        return output
    }

    func pm2Save() async throws -> String {
        let orig = sshUser.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        run_pm2() {
          export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"
          [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
          command -v pm2 >/dev/null 2>&1 && pm2 save && return 0
          return 1
        }
        run_pm2 && exit 0
        if [ "$(id -u)" = 0 ] && [ -n '\(orig)' ] && [ '\(orig)' != root ]; then
          su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; pm2 save'
          exit $?
        fi
        exit 1
        """
        let result = await execAllowFail(script, timeout: 20)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "PM2 save failed" : output) }
        return output
    }

    func pm2Resurrect() async throws -> String {
        let orig = sshUser.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        run_pm2() {
          export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"
          [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
          command -v pm2 >/dev/null 2>&1 && pm2 resurrect && return 0
          return 1
        }
        run_pm2 && exit 0
        if [ "$(id -u)" = 0 ] && [ -n '\(orig)' ] && [ '\(orig)' != root ]; then
          su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; pm2 resurrect'
          exit $?
        fi
        exit 1
        """
        let result = await execAllowFail(script, timeout: 25)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "PM2 resurrect failed" : output) }
        return output
    }

    func fetchPM2DiskUsage() async -> PM2DiskUsage {
        let orig = sshUser.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        python3 - '\(orig)' << 'PY'
        import json, os, sys
        orig = sys.argv[1] if len(sys.argv) > 1 else ""
        homes = [os.path.expanduser("~/.pm2"), "/root/.pm2"]
        if orig and orig != "root":
            homes.append("/home/%s/.pm2" % orig)
        seen, rows = set(), []
        def du(path):
            total = 0
            if os.path.isfile(path):
                try:
                    return os.path.getsize(path)
                except OSError:
                    return 0
            if not os.path.isdir(path):
                return 0
            for root, dirs, files in os.walk(path):
                for f in files:
                    try:
                        total += os.path.getsize(os.path.join(root, f))
                    except OSError:
                        pass
            return total
        for h in homes:
            h = os.path.realpath(h)
            if h in seen or not os.path.isdir(h):
                continue
            seen.add(h)
            logs = du(os.path.join(h, "logs"))
            extra = 0
            for name in ("pm2.log", "pm2.pid", "agent.log"):
                extra += du(os.path.join(h, name))
            extra += du(os.path.join(h, "pids"))
            rows.append({"home": h, "total": du(h), "logs": logs, "extra": extra})
        pick = max(rows, key=lambda r: r["total"]) if rows else {"home": "", "total": 0, "logs": 0, "extra": 0}
        print(json.dumps(pick))
        PY
        """
        let result = await execAllowFail(script, timeout: 20)
        let text = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.status == 0,
              let data = text.split(separator: "\n").last(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }).map(String.init)?.data(using: .utf8),
              let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return PM2DiskUsage(raw: text.isEmpty ? "Could not read PM2 storage" : text)
        }
        let home = String(describing: row["home"] ?? "")
        let logs = int64(row["logs"])
        let extra = int64(row["extra"])
        let total = int64(row["total"])
        var lines: [String] = []
        if !home.isEmpty { lines.append("PM2 home: \(home)") }
        lines.append("Total: \(Formatters.bytes(total))")
        lines.append("Logs: \(Formatters.bytes(logs))")
        lines.append("Other (pm2.log, pids): \(Formatters.bytes(extra))")
        lines.append("Junk (logs + temp): \(Formatters.bytes(logs + extra))")
        return PM2DiskUsage(home: home, totalBytes: total, logsBytes: logs, extraBytes: extra, raw: lines.joined(separator: "\n"))
    }

    func flushPM2Logs() async throws -> String {
        let orig = sshUser.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        run_pm2() {
          export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"
          [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
          command -v pm2 >/dev/null 2>&1 && pm2 flush && return 0
          return 1
        }
        run_pm2 && ST=0 || ST=1
        if [ $ST -ne 0 ] && [ "$(id -u)" = 0 ] && [ -n '\(orig)' ] && [ '\(orig)' != root ]; then
          su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; pm2 flush'
          ST=$?
        fi
        python3 - '\(orig)' << 'PY'
        import os, sys
        orig = sys.argv[1] if len(sys.argv) > 1 else ""
        homes = [os.path.expanduser("~/.pm2"), "/root/.pm2"]
        if orig and orig != "root":
            homes.append("/home/%s/.pm2" % orig)
        for h in homes:
            if not os.path.isdir(h):
                continue
            for name in ("pm2.log", "agent.log"):
                p = os.path.join(h, name)
                if os.path.isfile(p):
                    open(p, "w").close()
            logs = os.path.join(h, "logs")
            if os.path.isdir(logs):
                for f in os.listdir(logs):
                    fp = os.path.join(logs, f)
                    if os.path.isfile(fp):
                        open(fp, "w").close()
        print("flushed PM2 logs")
        PY
        exit 0
        """
        let result = await execAllowFail(script, timeout: 30)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "PM2 flush failed" : output) }
        return output
    }

    private func int64(_ value: Any?) -> Int64 {
        Self.int64Value(value)
    }

    func fetchDockerFast() async throws -> [DockerContainer] {
        let list = await execAllowFail(#"docker ps -a --format '{{json .}}'"#, timeout: 15)
        if list.status != 0 {
            let msg = [list.stderr, list.stdout].joined(separator: "\n")
            if msg.localizedCaseInsensitiveContains("not found") || msg.contains("command not found") {
                throw RemoteError.failed("Docker is not installed or not in PATH")
            }
            if msg.localizedCaseInsensitiveContains("cannot connect") || msg.localizedCaseInsensitiveContains("daemon") {
                throw RemoteError.failed("Docker daemon is not running")
            }
            throw RemoteError.failed(msg.isEmpty ? "Docker list failed" : msg)
        }
        return Self.parseDocker(list.stdout, stats: [:])
    }

    func fetchDockerStats() async -> [String: (Double, Int)] {
        let statsOut = await execAllowFail(#"docker stats --no-stream --format '{{json .}}'"#, timeout: 25)
        guard statsOut.status == 0 else { return [:] }
        return Self.parseDockerStats(statsOut.stdout)
    }

    func fetchDockerSizes() async -> [String: (size: String, sizeBytes: Int64, virtualSizeBytes: Int64)] {
        let out = await execAllowFail(#"docker ps -a -s --format '{{json .}}'"#, timeout: 25)
        guard out.status == 0 else { return [:] }
        var map: [String: (size: String, sizeBytes: Int64, virtualSizeBytes: Int64)] = [:]
        for line in out.stdout.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
                  let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let fullId = String(describing: row["ID"] ?? row["Id"] ?? "")
            let id = String(fullId.prefix(12))
            guard !id.isEmpty else { continue }
            let rawSize = String(describing: row["Size"] ?? row["size"] ?? "").trimmingCharacters(in: .whitespaces)
            let parsed = Self.parseDockerSizeString(rawSize)
            if !parsed.size.isEmpty || parsed.sizeBytes > 0 || parsed.virtualSizeBytes > 0 {
                map[id] = parsed
            }
        }
        return map
    }

    func fetchDockerProjectMeta(for containers: [DockerContainer]) async -> [String: (path: String?, branch: String?)] {
        let projectContainers = containers.filter { !$0.isUtility }
        guard !projectContainers.isEmpty else { return [:] }

        let payloadList: [[String: String]] = projectContainers.map { c in
            var item: [String: String] = ["id": c.id, "name": c.name]
            if let p = c.projectPath, !p.isEmpty { item["path"] = p }
            if let cp = c.composeProject, !cp.isEmpty { item["composeProject"] = cp }
            return item
        }

        guard let jsonData = try? JSONSerialization.data(withJSONObject: payloadList, options: []),
              let b64 = String(data: jsonData.base64EncodedData(), encoding: .utf8) else {
            return [:]
        }

        let script = """
        set +e
        python3 - '\(b64)' << 'PY' 2>/dev/null || true
        import sys, json, os, subprocess, base64

        try:
            items = json.loads(base64.b64decode(sys.argv[1]).decode('utf-8'))
        except Exception:
            items = []

        def fast_branch(cand):
            hf = os.path.join(cand, ".git", "HEAD")
            if os.path.isfile(hf):
                try:
                    txt = open(hf, "r", errors="ignore").read().strip()
                    if txt.startswith("ref: refs/heads/"):
                        return txt[16:]
                    if txt.startswith("ref: "):
                        return txt[5:]
                except Exception:
                    pass
            if os.path.exists(os.path.join(cand, ".git")):
                try:
                    b = subprocess.check_output(["git", "-C", cand, "branch", "--show-current"], stderr=subprocess.DEVNULL, timeout=2, text=True).strip()
                    if not b:
                        b = subprocess.check_output(["git", "-C", cand, "rev-parse", "--abbrev-ref", "HEAD"], stderr=subprocess.DEVNULL, timeout=2, text=True).strip()
                    if b in ("HEAD", "origin") or b.startswith("(HEAD"):
                        try:
                            b = subprocess.check_output(["git", "-C", cand, "describe", "--tags", "--exact-match"], stderr=subprocess.DEVNULL, timeout=2, text=True).strip()
                        except Exception:
                            try:
                                b = subprocess.check_output(["git", "-C", cand, "rev-parse", "--short", "HEAD"], stderr=subprocess.DEVNULL, timeout=2, text=True).strip()
                            except Exception:
                                b = ""
                    return b
                except Exception:
                    pass
            return ""

        results = {}
        for item in items:
            cid = item.get('id', '')
            cname = item.get('name', '')
            cproj = item.get('composeProject', '')
            explicit_path = item.get('path', '')

            candidates = []
            if explicit_path:
                candidates.append(explicit_path)
            if cname:
                candidates.extend([f"/var/www/{cname}", f"/home/ubuntu/{cname}", f"/root/{cname}"])
            if cproj and cproj != cname:
                candidates.extend([f"/var/www/{cproj}", f"/home/ubuntu/{cproj}", f"/root/{cproj}"])

            resolved_path = None
            branch = ""
            for cand in candidates:
                if os.path.isdir(cand):
                    resolved_path = cand
                    branch = fast_branch(cand)
                    break

            results[cid] = {'path': resolved_path, 'branch': branch}

        print(json.dumps(results))
        PY
        """
        let out = await execAllowFail(script, timeout: 15)
        guard out.status == 0,
              let line = out.stdout.split(separator: "\n").last(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }),
              let data = String(line).data(using: .utf8),
              let map = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
            return [:]
        }
        var res: [String: (path: String?, branch: String?)] = [:]
        for (cid, info) in map {
            let p = (info["path"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let b = (info["branch"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            res[cid] = (p, b)
        }
        return res
    }

    func fetchDocker() async throws -> [DockerContainer] {
        async let statsTask = fetchDockerStats()
        var list = await execAllowFail(#"docker ps -a -s --format '{{json .}}'"#, timeout: 25)
        if list.status != 0 {
            list = await execAllowFail(#"docker ps -a --format '{{json .}}'"#, timeout: 20)
        }
        if list.status != 0 {
            let msg = [list.stderr, list.stdout].joined(separator: "\n")
            if msg.localizedCaseInsensitiveContains("not found") || msg.contains("command not found") {
                throw RemoteError.failed("Docker is not installed or not in PATH")
            }
            if msg.localizedCaseInsensitiveContains("cannot connect") || msg.localizedCaseInsensitiveContains("daemon") {
                throw RemoteError.failed("Docker daemon is not running")
            }
            throw RemoteError.failed(msg.isEmpty ? "Docker list failed" : msg)
        }
        let stats = await statsTask
        var containers = Self.parseDocker(list.stdout, stats: stats)
        containers = await enrichDockerContainers(containers)
        return containers
    }

    private func enrichDockerContainers(_ containers: [DockerContainer]) async -> [DockerContainer] {
        var enriched = containers
        let meta = await fetchDockerProjectMeta(for: enriched)
        for idx in enriched.indices {
            if let info = meta[enriched[idx].id] {
                if let p = info.path { enriched[idx].projectPath = p }
                if let b = info.branch { enriched[idx].branch = b }
            }
        }
        return enriched
    }


    func dockerAction(id: String, action: String) async throws -> String {
        let allowed = Set(["start", "stop", "restart", "pause", "unpause", "kill", "rm", "rm-force"])
        guard allowed.contains(action) else { throw RemoteError.failed("Invalid Docker action") }
        let safe = id.replacingOccurrences(of: "'", with: "'\\''")
        let cmd: String
        if action == "rm-force" {
            cmd = "docker rm -f '\(safe)'"
        } else {
            cmd = "docker \(action) '\(safe)'"
        }
        let result = await execAllowFail(cmd, timeout: 30)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "Docker \(action) failed" : output) }
        return output
    }

    func dockerInspect(id: String) async throws -> String {
        let safe = id.replacingOccurrences(of: "'", with: "'\\''")
        let result = await execAllowFail("docker inspect '\(safe)'", timeout: 15)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "Docker inspect failed" : output) }
        return output
    }

    func fetchDockerImages() async -> [String] {
        await fetchDockerImageList()
            .map(\.ref)
            .filter { !$0.isEmpty && !$0.hasPrefix("<none>") }
    }

    func fetchDockerImageList() async -> [DockerImageInfo] {
        let result = await execAllowFail(#"docker images --format '{{json .}}'"#, timeout: 20)
        guard result.status == 0 else { return [] }
        return Self.parseDockerImages(result.stdout)
    }

    func fetchDockerDiskUsage() async -> DockerDiskUsage {
        let script = #"""
        set +e
        if ! command -v docker >/dev/null 2>&1; then
          echo 'ERR=Docker is not installed or not in PATH'
          exit 1
        fi
        python3 << 'PY'
        import json, re, subprocess, sys
        def to_bytes(s):
            s = (s or "").strip().upper().replace(" ", "")
            m = re.match(r"([0-9]*\.?[0-9]+)([KMGTPE]I?)?B?", s)
            if not m:
                return 0
            n = float(m.group(1) or 0)
            u = (m.group(2) or "").replace("I", "")
            mul = {"": 1, "K": 1000, "M": 1e6, "G": 1e9, "T": 1e12, "P": 1e15}.get(u, 1)
            return int(n * mul)
        try:
            raw = subprocess.check_output(["docker", "system", "df"], stderr=subprocess.STDOUT, text=True, timeout=18)
        except Exception as e:
            print("ERR=" + str(e))
            sys.exit(1)
        print(raw.rstrip())
        print("---JSON---")
        rows = []
        for line in raw.splitlines():
            t = line.strip()
            if not t or t.upper().startswith("TYPE"):
                continue
            kept = False
            kind = None
            for name in ("Build Cache", "Local Volumes", "Containers", "Images"):
                if t.startswith(name):
                    kind = name
                    rest = t[len(name):].split()
                    if name == "Local Volumes":
                        kept = True
                    break
            if not kind:
                continue
            if len(rest) < 3:
                continue
            size = rest[2]
            reclaim = rest[3] if len(rest) > 3 else "0B"
            rows.append({
                "type": kind,
                "size": size,
                "reclaimable": " ".join(rest[3:]) if len(rest) > 3 else reclaim,
                "bytes": to_bytes(reclaim),
                "kept": kept,
            })
        junk = sum(r["bytes"] for r in rows if not r["kept"])
        vols = sum(r["bytes"] for r in rows if r["kept"])
        print(json.dumps({"junk": junk, "volumes": vols, "rows": rows}))
        PY
        """#
        let result = await execAllowFail(script, timeout: 25)
        let text = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 || text.contains("ERR=") {
            let msg = text.split(separator: "\n").first(where: { $0.hasPrefix("ERR=") }).map { String($0.dropFirst(4)) }
            return DockerDiskUsage(raw: msg ?? (text.isEmpty ? "Could not read Docker disk usage" : text))
        }
        return Self.parseDockerDiskUsage(text)
    }

    func dockerRemoveImage(_ ref: String) async throws -> String {
        let img = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isDockerImageRef(img) else { throw RemoteError.failed("Invalid image name") }
        let result = await execAllowFail("docker rmi '\(quoted(img))'", timeout: 60)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "Failed to remove image" : output) }
        return output
    }

    func quoted(_ value: String) -> String {
        value.replacingOccurrences(of: "'", with: "'\\''")
    }

    func dockerJobCommand(body: String, jobID: UUID) -> String {
        let pidFile = "/tmp/stt-docker-\(jobID.uuidString).pid"
        return """
        set +e
        pidfile='\(pidFile)'
        cleanup() { rm -f "$pidfile"; }
        trap cleanup EXIT
        (
        \(body)
        ) &
        echo $! > "$pidfile"
        wait "$(cat "$pidfile")"
        status=$?
        exit "$status"
        """
    }

    func dockerInterrupt(jobID: UUID) async {
        let pidFile = "/tmp/stt-docker-\(jobID.uuidString).pid"
        _ = await execAllowFail(
            """
            if [ -f '\(pidFile)' ]; then
              pid=$(cat '\(pidFile)' 2>/dev/null || true)
              if [ -n "$pid" ]; then
                kill -INT -"$pid" 2>/dev/null || kill -INT "$pid" 2>/dev/null || true
                sleep 0.3
                kill -TERM -"$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
                sleep 0.2
                kill -KILL -"$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
              fi
              rm -f '\(pidFile)'
            fi
            """,
            timeout: 10
        )
    }

    func dockerSearch(query: String) async -> [DockerHubImage] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2, q.count < 80 else { return [] }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_/"))
        guard q.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return [] }
        let safe = q.replacingOccurrences(of: "'", with: "'\\''")
        let result = await execAllowFail(
            "docker search --limit 15 --format '{{.Name}}|{{.StarCount}}|{{.IsOfficial}}|{{.Description}}' '\(safe)'",
            timeout: 20
        )
        guard result.status == 0 else { return [] }
        return result.stdout
            .split(whereSeparator: \.isNewline)
            .compactMap { line in
                let parts = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
                guard let rawName = parts.first else { return nil }
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return nil }
                let stars = parts.count > 1 ? Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0 : 0
                let officialFlag = parts.count > 2 ? parts[2].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : ""
                let official = officialFlag == "true" || officialFlag == "[ok]" || officialFlag == "ok"
                let description = parts.count > 3 ? parts[3].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                return DockerHubImage(name: name, description: description, stars: stars, official: official)
            }
    }

    func dockerPull(image: String) async throws -> String {
        let img = image.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isDockerImageRef(img) else { throw RemoteError.failed("Invalid image name") }
        let safe = img.replacingOccurrences(of: "'", with: "'\\''")
        let result = await execAllowFail("docker pull '\(safe)'", timeout: 300)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "docker pull failed" : output) }
        return output
    }

    func dockerRun(
        image: String,
        name: String,
        ports: [String],
        env: [String],
        restart: String,
        detach: Bool,
        extraArgs: String
    ) async throws -> String {
        let img = image.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isDockerImageRef(img) else { throw RemoteError.failed("Invalid image name") }

        let restartValue = restart.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowedRestart = Set(["no", "always", "unless-stopped", "on-failure"])
        if !restartValue.isEmpty && !allowedRestart.contains(restartValue) {
            throw RemoteError.failed("Invalid restart policy")
        }

        var parts = ["docker run"]
        if detach { parts.append("-d") }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            guard Self.isDockerName(trimmedName) else { throw RemoteError.failed("Invalid container name") }
            parts.append("--name '\(trimmedName)'")
        }
        if !restartValue.isEmpty && restartValue != "no" {
            parts.append("--restart \(restartValue)")
        }
        for port in ports {
            let p = port.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !p.isEmpty else { continue }
            guard Self.isDockerPort(p) else { throw RemoteError.failed("Invalid port mapping: \(p)") }
            parts.append("-p '\(p)'")
        }
        for pair in env {
            let e = pair.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !e.isEmpty else { continue }
            guard Self.isEnvPair(e) else { throw RemoteError.failed("Invalid env var: \(e)") }
            let safe = e.replacingOccurrences(of: "'", with: "'\\''")
            parts.append("-e '\(safe)'")
        }

        let safeImage = img.replacingOccurrences(of: "'", with: "'\\''")
        parts.append("'\(safeImage)'")

        let extra = extraArgs.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            guard extra.range(of: "[;&|`$]", options: .regularExpression) == nil else {
                throw RemoteError.failed("Command args contain unsupported characters")
            }
            parts.append(extra)
        }

        let result = await execAllowFail(parts.joined(separator: " "), timeout: 120)
        let output = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(output.isEmpty ? "docker run failed" : output) }
        return output
    }

    private static func isDockerImageRef(_ s: String) -> Bool {
        guard !s.isEmpty, s.count < 256, !s.contains("..") else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_/:@"))
        return s.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    func acceptsDockerImage(_ s: String) -> Bool {
        Self.isDockerImageRef(s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func isDockerName(_ s: String) -> Bool {
        s.range(of: "^[a-zA-Z0-9][a-zA-Z0-9_.-]*$", options: .regularExpression) != nil
    }

    private static func isDockerPort(_ s: String) -> Bool {
        let allowed = CharacterSet.decimalDigits.union(CharacterSet(charactersIn: ".:"))
        return !s.isEmpty && s.count < 64 && s.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func isEnvPair(_ s: String) -> Bool {
        guard let eq = s.firstIndex(of: "=") else { return false }
        let key = String(s[..<eq])
        return key.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil
    }

    func fetchPM2LogSnapshot(target: String?, lines: Int = 4000) async throws -> String {
        let n = max(100, min(lines, 20_000))
        let orig = sshUser.replacingOccurrences(of: "'", with: "'\\''")
        let rawTarget = (target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawTarget.isEmpty {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
            guard rawTarget.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
                throw RemoteError.failed("Invalid PM2 process name")
            }
        }
        let safe = rawTarget.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        PYTHONUNBUFFERED=1 python3 -u - '\(orig)' '\(safe)' '\(n)' << 'PY'
        import os, re, sys
        orig = sys.argv[1] if len(sys.argv) > 1 else ""
        target = sys.argv[2] if len(sys.argv) > 2 else ""
        limit = int(sys.argv[3]) if len(sys.argv) > 3 else 4000
        homes = [os.path.expanduser("~/.pm2"), "/root/.pm2"]
        if orig and orig != "root":
            homes.append("/home/%s/.pm2" % orig)
        seen = set()
        files = []
        name_re = re.compile(r"^(.*?)(?:-out|-error)(?:-\\d+)?\\.log$")
        for h in homes:
            logs = os.path.join(os.path.realpath(h), "logs")
            if logs in seen or not os.path.isdir(logs):
                continue
            seen.add(logs)
            try:
                names = os.listdir(logs)
            except OSError:
                continue
            for name in names:
                if not name.endswith(".log"):
                    continue
                m = name_re.match(name)
                if not m:
                    continue
                proc = m.group(1)
                if target and proc != target and not name.startswith(target + "-"):
                    continue
                path = os.path.join(logs, name)
                try:
                    size = os.path.getsize(path)
                except OSError:
                    continue
                files.append((size, proc, path))
        files.sort(key=lambda t: (0 if "-out" in os.path.basename(t[2]) else 1, -t[0]))
        files = files[:16]
        if not files:
            print("SCTL_EMPTY=1")
            sys.exit(2)
        per = limit if target else max(250, limit // max(1, len(files)))
        def tail_lines(path, n, cap=2_000_000):
            try:
                with open(path, "rb") as f:
                    f.seek(0, os.SEEK_END)
                    size = f.tell()
                    start = max(0, size - cap)
                    f.seek(start)
                    data = f.read()
                    if start:
                        i = data.find(b"\\n")
                        if i != -1:
                            data = data[i + 1:]
                    lines = data.splitlines()[-n:]
                    return [ln.decode("utf-8", "replace") for ln in lines]
            except OSError:
                return []
        printed = 0
        for _, proc, path in files:
            rows = tail_lines(path, per)
            if not rows:
                continue
            print("SCTL_PROC=%s" % proc)
            print("SCTL_FILE=%s" % os.path.basename(path))
            for row in rows:
                print(row)
                printed += 1
        if printed == 0:
            print("SCTL_EMPTY=1")
            sys.exit(2)
        print("SCTL_END=%d" % printed)
        PY
        ST=$?
        [ $ST -eq 0 ] && exit 0
        FOUND=0
        for dir in "$HOME/.pm2/logs" /root/.pm2/logs /home/'\(orig)'/.pm2/logs; do
          [ -d "$dir" ] || continue
          for f in "$dir"/*-out*.log "$dir"/*-error*.log; do
            [ -f "$f" ] || continue
            base=$(basename "$f")
            proc=${base%-error*}
            proc=${proc%-out*}
            if [ -n '\(safe)' ] && [ "$proc" != '\(safe)' ]; then
              continue
            fi
            echo "SCTL_PROC=$proc"
            echo "SCTL_FILE=$base"
            tail -n \(n) "$f" 2>/dev/null
            FOUND=1
          done
        done
        [ $FOUND -eq 1 ] && exit 0
        export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"
        [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
        if command -v pm2 >/dev/null 2>&1; then
          echo 'SCTL_PROC=\(safe)'
          if [ -n '\(safe)' ]; then
            pm2 logs '\(safe)' --lines \(n) --nostream --timestamp --raw 2>/dev/null || pm2 logs '\(safe)' --lines \(n) --nostream --timestamp
          else
            pm2 logs --lines \(n) --nostream --timestamp --raw 2>/dev/null || pm2 logs --lines \(n) --nostream --timestamp
          fi
          exit 0
        fi
        if [ "$(id -u)" = 0 ] && [ -n '\(orig)' ] && [ '\(orig)' != root ]; then
          echo 'SCTL_PROC=\(safe)'
          if [ -n '\(safe)' ]; then
            su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; pm2 logs '\''\(safe)'\'' --lines \(n) --nostream --timestamp'
          else
            su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; pm2 logs --lines \(n) --nostream --timestamp'
          fi
          exit $?
        fi
        echo "Could not read PM2 logs" >&2
        exit 1
        """
        let result = await execAllowFail(script, timeout: 75)
        let output = [result.stdout, result.stderr].joined(separator: "\n")
        let dump = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? result.stderr
            : result.stdout
        if dump.contains("SCTL_PROC=") || dump.contains("[") || HTTPLogParser.looksLikeRequest(dump) {
            return dump
        }
        if result.status != 0 {
            let msg = output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw RemoteError.failed(msg.isEmpty ? "Could not read PM2 logs" : msg)
        }
        return dump
    }

    func pm2LogsCommand(target: String?, lines: Int = 200, mode: String? = nil) -> String {
        let orig = sshUser.replacingOccurrences(of: "'", with: "'\\''")
        let n = max(0, min(lines, 2000))
        let modeFlag = mode == "err" ? " --err" : mode == "out" ? " --out" : ""
        let nameArg: String
        let suNameArg: String
        if let target, !target.isEmpty {
            let safe = target.replacingOccurrences(of: "'", with: "'\\''")
            nameArg = " '\(safe)'"
            suNameArg = " '\\''\(safe)\\''"
        } else {
            nameArg = ""
            suNameArg = ""
        }
        return """
        set +e
        run_logs() {
          export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"
          [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
          [ -s "$HOME/.profile" ] && . "$HOME/.profile" >/dev/null 2>&1
          command -v pm2 >/dev/null 2>&1 || return 1
          if command -v stdbuf >/dev/null 2>&1; then
            exec stdbuf -oL -eL pm2 logs\(nameArg)\(modeFlag) --lines \(n) --timestamp
          fi
          exec pm2 logs\(nameArg)\(modeFlag) --lines \(n) --timestamp
        }
        run_logs
        if [ "$(id -u)" = 0 ] && [ -n '\(orig)' ] && [ '\(orig)' != root ]; then
          if command -v stdbuf >/dev/null 2>&1; then
            exec su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; command -v pm2 >/dev/null && exec stdbuf -oL -eL pm2 logs\(suNameArg)\(modeFlag) --lines \(n) --timestamp; exit 1'
          fi
          exec su - '\(orig)' -c 'export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"; [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; command -v pm2 >/dev/null && exec pm2 logs\(suNameArg)\(modeFlag) --lines \(n) --timestamp; exit 1'
        fi
        echo "pm2 not found in PATH" >&2
        exit 1
        """
    }

    func dockerLogsCommand(id: String, lines: Int = 200) -> String {
        let safe = id.replacingOccurrences(of: "'", with: "'\\''")
        let n = max(20, min(lines, 2000))
        return "docker logs -f --tail \(n) --timestamps '\(safe)'"
    }

    func hasRunningMongo() async -> Bool {
        let result = await execAllowFail("docker ps --format '{{.Image}} {{.Names}}'", timeout: 12)
        guard result.status == 0 else { return false }
        for line in result.stdout.split(separator: "\n") {
            let hay = line.lowercased()
            if hay.contains("mongo"), !hay.contains("express"), !hay.contains("exporter") {
                return true
            }
        }
        return false
    }

    func fetchMongoInstances() async throws -> [MongoInstance] {
        let containers = try await fetchDocker()
        var instances: [MongoInstance] = []
        for c in containers where c.isMongo && c.status == "running" {
            let env = await inspectContainerEnv(id: c.id)
            var user = env["MONGO_INITDB_ROOT_USERNAME"]
                ?? env["MONGODB_ROOT_USER"]
                ?? env["MONGO_INITDB_ROOT_USER"]
                ?? env["MONGO_ROOT_USER"]
                ?? env["MONGO_ROOT_USERNAME"]
                ?? env["MONGODB_ROOT_USERNAME"]
                ?? env["MONGO_USERNAME"]
                ?? env["MONGODB_USERNAME"]
                ?? env["MONGO_USER"]
                ?? env["MONGODB_USER"]
                ?? env["ME_CONFIG_MONGODB_ADMINUSERNAME"]
                ?? env["DATABASE_USER"]
                ?? env["DB_USER"]
                ?? ""
            var pass = env["MONGO_INITDB_ROOT_PASSWORD"]
                ?? env["MONGODB_ROOT_PASSWORD"]
                ?? env["MONGO_INITDB_ROOT_PASS"]
                ?? env["MONGO_ROOT_PASSWORD"]
                ?? env["MONGO_ROOT_PASS"]
                ?? env["MONGODB_ROOT_PASS"]
                ?? env["MONGO_PASSWORD"]
                ?? env["MONGODB_PASSWORD"]
                ?? env["MONGO_PASS"]
                ?? env["MONGODB_PASS"]
                ?? env["ME_CONFIG_MONGODB_ADMINPASSWORD"]
                ?? env["DATABASE_PASSWORD"]
                ?? env["DB_PASS"]
                ?? ""
            let adb = env["MONGO_AUTH_SOURCE"]
                ?? env["MONGO_INITDB_DATABASE"]
                ?? env["MONGODB_DATABASE"]
                ?? env["MONGO_AUTH_DB"]
                ?? env["MONGO_DATABASE"]
                ?? "admin"

            // If credentials not found in container inspect, check compose working dir .env
            if user.isEmpty || pass.isEmpty {
                let wd = c.labels["com.docker.compose.project.working_dir"] ?? c.projectPath ?? ""
                if !wd.isEmpty {
                    let safeWd = wd.replacingOccurrences(of: "'", with: "'\\''")
                    let res = await execAllowFail("cat '\(safeWd)/.env' 2>/dev/null", timeout: 4)
                    if res.status == 0 && !res.stdout.isEmpty {
                        var envMap: [String: String] = [:]
                        for line in res.stdout.split(separator: "\n") {
                            let trimmed = line.trimmingCharacters(in: .whitespaces)
                            if trimmed.hasPrefix("#") { continue }
                            let parts = trimmed.split(separator: "=", maxSplits: 1)
                            if parts.count == 2 {
                                let k = String(parts[0]).trimmingCharacters(in: .whitespaces)
                                let v = String(parts[1]).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                                envMap[k] = v
                            }
                        }
                        if user.isEmpty {
                            user = envMap["MONGO_INITDB_ROOT_USERNAME"]
                                ?? envMap["MONGODB_ROOT_USER"]
                                ?? envMap["MONGO_INITDB_ROOT_USER"]
                                ?? envMap["MONGO_ROOT_USERNAME"]
                                ?? envMap["MONGO_USERNAME"]
                                ?? envMap["MONGO_USER"]
                                ?? envMap["MONGODB_USER"]
                                ?? ""
                        }
                        if pass.isEmpty {
                            pass = envMap["MONGO_INITDB_ROOT_PASSWORD"]
                                ?? envMap["MONGODB_ROOT_PASSWORD"]
                                ?? envMap["MONGO_INITDB_ROOT_PASS"]
                                ?? envMap["MONGO_ROOT_PASSWORD"]
                                ?? envMap["MONGO_PASSWORD"]
                                ?? envMap["MONGO_PASS"]
                                ?? envMap["MONGODB_PASS"]
                                ?? ""
                        }
                    }
                }
            }

            instances.append(MongoInstance(
                id: c.id,
                name: c.name,
                image: c.image,
                status: c.status,
                ports: c.ports,
                username: user,
                password: pass,
                authDB: adb
            ))
        }
        return instances
    }

    func mongoListDatabases(container: String, username: String, password: String, authDB: String) async throws -> [MongoDatabase] {
        let js = """
        \(Self.mongoDumpJS)
        dump(db.adminCommand({ listDatabases: 1 }));
        """
        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        guard let map = obj as? [String: Any],
              let arr = map["databases"] as? [[String: Any]] else {
            throw RemoteError.parse("Could not list MongoDB databases")
        }
        return arr.compactMap { row in
            let name = String(describing: row["name"] ?? "")
            guard !name.isEmpty else { return nil }
            return MongoDatabase(
                name: name,
                size: Int64(Self.jsonInt(row["sizeOnDisk"])),
                empty: (row["empty"] as? Bool) ?? false
            )
        }.sorted { $0.name < $1.name }
    }

    func mongoListCollections(container: String, database: String, username: String, password: String, authDB: String) async throws -> [MongoCollection] {
        let dbName = Self.jsString(database)
        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const names = d.getCollectionNames().sort();
        const cols = names.map(n => {
          let count = 0;
          try { count = d.getCollection(n).estimatedDocumentCount(); } catch (e) {}
          return { name: n, count: count };
        });
        dump(cols);
        """
        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        guard let arr = obj as? [[String: Any]] else {
            throw RemoteError.parse("Could not list collections")
        }
        return arr.compactMap { row in
            let name = String(describing: row["name"] ?? "")
            guard !name.isEmpty else { return nil }
            return MongoCollection(name: name, count: Self.jsonInt(row["count"]))
        }
    }

    func mongoFind(
        container: String,
        database: String,
        collection: String,
        query: String,
        skip: Int,
        limit: Int,
        username: String,
        password: String,
        authDB: String
    ) async throws -> (total: Int, docs: [MongoDocument]) {
        let rawQ = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = Self.normalizeMongoQuery(rawQ)
        if !q.isEmpty && q != "{}" {
            guard let data = q.data(using: .utf8),
                  (try? JSONSerialization.jsonObject(with: data)) != nil else {
                throw RemoteError.failed("Query must be valid JSON, e.g. {\"status\":\"active\"} or {_id: ObjectId(\"...\")}")
            }
        }
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)
        let qJSON = Self.jsString(q.isEmpty ? "{}" : q)
        let lim = max(1, min(limit, 200))
        let sk = max(0, skip)
        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const c = d.getCollection("\(colName)");
        const q = (typeof EJSON !== 'undefined' ? EJSON.parse : JSON.parse)("\(qJSON)");
        let total = 0;
        try { total = c.estimatedDocumentCount(); } catch (e) {}
        const docs = c.find(q).sort({ _id: -1 }).skip(\(sk)).limit(\(lim)).toArray();
        dump({ total: total, docs: docs });
        """
        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        guard let map = obj as? [String: Any] else {
            throw RemoteError.parse("Could not read documents")
        }
        let total = Self.jsonInt(map["total"])
        let rawDocs = map["docs"] as? [Any] ?? []
        let docs: [MongoDocument] = rawDocs.enumerated().map { idx, item in
            let pretty = Self.prettyJSON(item)
            let objectID = Self.mongoDocID(item) ?? "doc-\(idx)"
            return MongoDocument(id: "\(objectID)-\(idx)", objectID: objectID, pretty: pretty)
        }
        return (total, docs)
    }

    func mongoAggregate(
        container: String,
        database: String,
        collection: String,
        pipeline: String,
        skip: Int,
        limit: Int,
        username: String,
        password: String,
        authDB: String
    ) async throws -> (total: Int, docs: [MongoDocument]) {
        let raw = pipeline.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = raw.isEmpty ? "[]" : raw
        guard let data = body.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data),
              parsed is [Any] else {
            throw RemoteError.failed("Pipeline must be a JSON array, e.g. [{ \"$match\": {} }]")
        }
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)
        let pipeJSON = Self.jsString(body)
        let lim = max(1, min(limit, 200))
        let sk = max(0, skip)
        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const c = d.getCollection("\(colName)");
        const pipeline = (typeof EJSON !== 'undefined' ? EJSON.parse : JSON.parse)("\(pipeJSON)");
        if (!Array.isArray(pipeline)) throw new Error("Pipeline must be an array");
        const out = c.aggregate(pipeline.concat([
          { $facet: { total: [{ $count: "n" }], docs: [{ $skip: \(sk) }, { $limit: \(lim) }] } }
        ])).toArray();
        const row = out[0] || { total: [], docs: [] };
        const total = (row.total && row.total[0] && row.total[0].n) ? row.total[0].n : 0;
        dump({ total: total, docs: row.docs || [] });
        """
        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB, timeout: 60)
        guard let map = obj as? [String: Any] else {
            throw RemoteError.parse("Could not run aggregation")
        }
        let total = Self.jsonInt(map["total"])
        let rawDocs = map["docs"] as? [Any] ?? []
        let docs: [MongoDocument] = rawDocs.enumerated().map { idx, item in
            let pretty = Self.prettyJSON(item)
            let objectID = Self.mongoDocID(item) ?? "row-\(idx)"
            return MongoDocument(id: "\(objectID)-\(idx)", objectID: objectID, pretty: pretty)
        }
        return (total, docs)
    }

    func mongoCreateDatabase(
        container: String,
        name: String,
        collection: String,
        username: String,
        password: String,
        authDB: String
    ) async throws {
        let db = try Self.validateMongoDBName(name)
        let col = try Self.validateMongoCollectionName(collection)
        let dbName = Self.jsString(db)
        let colName = Self.jsString(col)
        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        try { d.createCollection("\(colName)"); }
        catch (e) {
          const m = String(e && e.message ? e.message : e);
          if (m.indexOf("already exists") === -1) throw e;
        }
        dump({ ok: 1, db: "\(dbName)", collection: "\(colName)" });
        """
        _ = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
    }

    func mongoCreateCollection(
        container: String,
        database: String,
        name: String,
        username: String,
        password: String,
        authDB: String
    ) async throws {
        let db = try Self.validateMongoDBName(database)
        let col = try Self.validateMongoCollectionName(name)
        let dbName = Self.jsString(db)
        let colName = Self.jsString(col)
        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        d.createCollection("\(colName)");
        dump({ ok: 1, collection: "\(colName)" });
        """
        _ = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
    }

    func mongoShellEval(
        container: String,
        database: String,
        code: String,
        username: String,
        password: String,
        authDB: String
    ) async throws -> String {
        let db = database.trimmingCharacters(in: .whitespacesAndNewlines)
        let dbName = Self.jsString(db.isEmpty ? "admin" : db)
        let encoded = Self.jsString(code)
        let js = """
        \(Self.mongoDumpJS)
        \(Self.mongoUnwrapJS)
        db = db.getSiblingDB("\(dbName)");
        try {
          const __r = eval("\(encoded)");
          dump(__sctl_unwrap(__r));
        } catch (e) {
          print("ERR=" + (e && e.message ? e.message : String(e)));
        }
        """
        let raw = try await mongoRunJS(container: container, javascript: js, username: username, password: password, authDB: authDB, timeout: 60)
        if raw.hasPrefix("ERR=") {
            throw RemoteError.failed(String(raw.dropFirst(4)))
        }
        if let obj = try? Self.extractJSON(raw) {
            if let s = obj as? String { return s }
            return Self.prettyJSON(obj)
        }
        return raw
    }

    private func inspectContainerEnv(id: String) async -> [String: String] {
        let safe = id.replacingOccurrences(of: "'", with: "'\\''")
        let result = await execAllowFail("docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' '\(safe)'", timeout: 12)
        var map: [String: String] = [:]
        for line in result.stdout.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                map[String(parts[0])] = String(parts[1])
            }
        }
        return map
    }

    private func mongoEval(
        container: String,
        javascript: String,
        username: String,
        password: String,
        authDB: String,
        timeout: TimeInterval = 45
    ) async throws -> Any {
        let raw = try await mongoRunJS(
            container: container,
            javascript: javascript,
            username: username,
            password: password,
            authDB: authDB,
            timeout: timeout
        )
        return try Self.extractJSON(raw)
    }

    private func mongoRunJS(
        container: String,
        javascript: String,
        username: String,
        password: String,
        authDB: String,
        timeout: TimeInterval = 45
    ) async throws -> String {
        let cid = container.replacingOccurrences(of: "'", with: "'\\''")
        let user = username.replacingOccurrences(of: "'", with: "'\\''")
        let pass = password.replacingOccurrences(of: "'", with: "'\\''")
        let adb = (authDB.isEmpty ? "admin" : authDB).replacingOccurrences(of: "'", with: "'\\''")
        let jsB64 = Data(javascript.utf8).base64EncodedString()
        let script = """
        set +e
        echo \(jsB64) | docker exec -i -e SCTL_MONGO_USER='\(user)' -e SCTL_MONGO_PASS='\(pass)' -e SCTL_MONGO_AUTH='\(adb)' '\(cid)' sh -c '
          JS_FILE="/tmp/sctl-mongo-$$.js"
          base64 -d > "$JS_FILE" || exit 1
          CLIENT=$(command -v mongosh || command -v mongo)
          if [ -z "$CLIENT" ]; then
            echo "ERR=No mongosh or mongo client inside this container"
            rm -f "$JS_FILE"
            exit 1
          fi
          if echo "$CLIENT" | grep -q mongosh; then EXTRA="--quiet --norc"; else EXTRA="--quiet"; fi
          if [ -n "$SCTL_MONGO_USER" ]; then
            "$CLIENT" $EXTRA -u "$SCTL_MONGO_USER" -p "$SCTL_MONGO_PASS" --authenticationDatabase "$SCTL_MONGO_AUTH" --file "$JS_FILE"
          else
            "$CLIENT" $EXTRA --file "$JS_FILE"
          fi
          STATUS=$?
          rm -f "$JS_FILE"
          exit $STATUS
        '
        """
        let result = await execAllowFail(script, timeout: timeout)
        let combined = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 {
            let errLine = combined.split(separator: "\n").first(where: { $0.hasPrefix("ERR=") }).map { String($0.dropFirst(4)) }
            var msg = errLine ?? combined
            if let serverErr = combined.split(separator: "\n").first(where: {
                $0.contains("MongoServerError:") || $0.contains("MongoError:") || $0.hasPrefix("Error:")
            }) {
                msg = String(serverErr).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if msg.localizedCaseInsensitiveContains("authentication failed") {
                msg = "Authentication failed — check username, password, and auth database"
            } else if msg.localizedCaseInsensitiveContains("requires authentication") {
                if username.isEmpty {
                    msg = "MongoServerError: Command requires authentication. Please provide database credentials."
                }
            } else if msg.localizedCaseInsensitiveContains("No mongosh") {
                msg = "No mongosh or mongo client inside this container"
            } else if msg.isEmpty {
                msg = "MongoDB command failed"
            }
            throw RemoteError.failed(msg)
        }
        if combined.hasPrefix("ERR=") {
            let first = combined.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? combined
            throw RemoteError.failed(String(first.dropFirst(4)))
        }
        return combined
    }

    private static let mongoDumpJS = """
    function dump(x) {
      if (typeof EJSON !== 'undefined') { print(EJSON.stringify(x)); }
      else { print(JSON.stringify(x)); }
    }
    """

    private static let mongoUnwrapJS = """
    function __sctl_unwrap(r) {
      if (typeof r === 'undefined') return { ok: 1 };
      if (r == null) return r;
      if (typeof r.toArray === 'function') {
        try { return r.toArray(); } catch (e) { return r; }
      }
      if (typeof r.hasNext === 'function') {
        const out = [];
        while (r.hasNext() && out.length < 200) out.push(r.next());
        return out;
      }
      if (r && typeof r.getName === 'function' && typeof r.getCollectionNames === 'function') {
        return { db: r.getName() };
      }
      return r;
    }
    """

    private static func validateMongoDBName(_ name: String) throws -> String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw RemoteError.failed("Database name is required") }
        guard t.count <= 64 else { throw RemoteError.failed("Database name is too long") }
        let banned = CharacterSet(charactersIn: "/\\. \"$*<>:|?")
        if t.unicodeScalars.contains(where: { banned.contains($0) }) {
            throw RemoteError.failed("Database name contains invalid characters")
        }
        return t
    }

    private static func validateMongoCollectionName(_ name: String) throws -> String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw RemoteError.failed("Collection name is required") }
        if t.contains("$") || t.contains("\0") {
            throw RemoteError.failed("Collection name contains invalid characters")
        }
        if t.lowercased().hasPrefix("system.") {
            throw RemoteError.failed("Cannot create a system collection")
        }
        return t
    }

    private static func jsString(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "")
    }

    private static func extractJSON(_ text: String) throws -> Any {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("ERR=") {
            throw RemoteError.failed(String(raw.dropFirst(4)))
        }
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            return obj
        }
        if let i = raw.firstIndex(of: "{"), let j = raw.lastIndex(of: "}"), i <= j {
            let slice = String(raw[i...j])
            if let data = slice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                return obj
            }
        }
        if let i = raw.firstIndex(of: "["), let j = raw.lastIndex(of: "]"), i <= j {
            let slice = String(raw[i...j])
            if let data = slice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                return obj
            }
        }
        throw RemoteError.parse(raw.isEmpty ? "Empty MongoDB response" : raw)
    }

    private static func prettyJSON(_ value: Any) -> String {
        let opts: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .fragmentsAllowed]
        if let data = try? JSONSerialization.data(withJSONObject: value, options: opts),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return String(describing: value)
    }

    static func normalizeMongoQuery(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "{}" { return "{}" }

        // 1. Replace ObjectId('...') or ObjectId("...") with {"$oid": "..."}
        if let oidRegex = try? NSRegularExpression(pattern: #"ObjectId\(["']([0-9a-fA-F]{24})["']\)"#, options: []) {
            let range = NSRange(s.startIndex..<s.endIndex, in: s)
            s = oidRegex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: #"{"$oid": "$1"}"#)
        }

        // 2. Replace ISODate('...') or ISODate("...") with {"$date": "..."}
        if let dateRegex = try? NSRegularExpression(pattern: #"ISODate\(["']([^"']+)["']\)"#, options: []) {
            let range = NSRange(s.startIndex..<s.endIndex, in: s)
            s = dateRegex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: #"{"$date": "$1"}"#)
        }

        // 3. Replace unquoted keys like { _id: or , action: with { "_id": or , "action":
        if let keyRegex = try? NSRegularExpression(pattern: #"([{,]\s*)([a-zA-Z_$][a-zA-Z0-9_$-]*)\s*:"#, options: []) {
            let range = NSRange(s.startIndex..<s.endIndex, in: s)
            s = keyRegex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: #"$1"$2":"#)
        }

        return s
    }

    private static func mongoDocID(_ value: Any) -> String? {
        guard let map = value as? [String: Any], let oid = map["_id"] else { return nil }
        if let s = oid as? String { return s }
        if let nested = oid as? [String: Any] {
            if let s = nested["$oid"] as? String { return s }
            if let s = nested["$id"] as? String { return s }
        }
        return String(describing: oid)
    }

    private static func jsonInt(_ any: Any?) -> Int {
        if let n = any as? Int { return n }
        if let n = any as? Int64 { return Int(n) }
        if let n = any as? Double { return Int(n) }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) ?? 0 }
        return 0
    }

    func fetchNginx() async throws -> NginxStatus {
        let script = #"""
        set +e
        ver=$(nginx -v 2>&1)
        if echo "$ver" | grep -qi 'not found\|No such'; then
          echo 'INSTALLED=0'
          echo 'RUNNING=0'
          echo 'VERSION='
          echo 'WORKERS=0'
          echo 'CONFIG_OK='
          echo 'CONFIG_OUT=Nginx is not installed or not in PATH'
          exit 0
        fi
        echo "INSTALLED=1"
        echo "VERSION=$(echo "$ver" | sed -n 's/.*nginx\/\([0-9.]*\).*/\1/p')"
        workers=$(pgrep -x nginx 2>/dev/null | wc -l | tr -d ' ')
        echo "WORKERS=$workers"
        if [ "${workers:-0}" -gt 0 ]; then echo 'RUNNING=1'; else echo 'RUNNING=0'; fi
        testout=$(nginx -t 2>&1; echo EXIT:$?)
        echo "CONFIG_OUT=$(echo "$testout" | tr '\n' '|' )"
        if echo "$testout" | grep -q 'EXIT:0'; then echo 'CONFIG_OK=1'; else echo 'CONFIG_OK=0'; fi
        """#
        let out = await execAllowFail(script, timeout: 12)
        return Self.parseNginx(out.stdout + "\n" + out.stderr)
    }

    func nginxTest() async throws -> (ok: Bool, message: String) {
        let result = await execAllowFail("nginx -t 2>&1 || sudo -n nginx -t 2>&1", timeout: 12)
        let msg = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (result.status == 0, msg)
    }

    func nginxReload() async throws -> String {
        let result = await execAllowFail("nginx -s reload 2>&1 || sudo -n nginx -s reload 2>&1", timeout: 12)
        let msg = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(msg.isEmpty ? "Nginx reload failed" : msg) }
        return msg.isEmpty ? "Nginx reloaded" : msg
    }

    func fetchNginxSites() async throws -> [NginxSite] {
        let script = #"""
        en=/etc/nginx/sites-enabled
        av=/etc/nginx/sites-available
        [ -d "$av" ] || av=/etc/nginx/conf.d
        [ -d "$en" ] || en="$av"
        echo "ENABLED_DIR=$en"
        echo "AVAILABLE_DIR=$av"
        echo '---ENABLED---'
        ls -1 "$en" 2>/dev/null
        echo '---AVAILABLE---'
        ls -1 "$av" 2>/dev/null
        echo '---FILES---'
        if [ -f /etc/nginx/nginx.conf ]; then
          echo "CONF:/etc/nginx/nginx.conf:nginx.conf:1"
        fi
        if [ -d /etc/nginx/sites-available ]; then
          for f in /etc/nginx/sites-available/*; do
            [ -f "$f" ] || continue
            bn="$(basename "$f")"
            if [ -e "/etc/nginx/sites-enabled/$bn" ]; then
              echo "SITE:$f:$bn:1"
            else
              echo "SITE:$f:$bn:0"
            fi
          done
        fi
        if [ -d /etc/nginx/sites-enabled ]; then
          for f in /etc/nginx/sites-enabled/*; do
            [ -f "$f" ] || continue
            bn="$(basename "$f")"
            if [ ! -e "/etc/nginx/sites-available/$bn" ]; then
              echo "SITE:$f:$bn:1"
            fi
          done
        fi
        if [ -d /etc/nginx/conf.d ]; then
          for f in /etc/nginx/conf.d/*; do
            [ -f "$f" ] || continue
            bn="$(basename "$f")"
            echo "SITE:$f:$bn:1"
          done
        fi
        """#
        let out = try await exec(script, timeout: 10)
        return Self.parseSites(out)
    }

    func readNginxSite(name: String, path: String? = nil) async throws -> (path: String, content: String) {
        let safeName = name.replacingOccurrences(of: "'", with: "'\\''")
        let safePath = (path ?? "").replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        target='\(safePath)'
        if [ -n "$target" ] && [ -f "$target" ]; then
          echo "PATH=$target"
          echo '---'
          cat "$target" 2>/dev/null || sudo -n cat "$target" 2>/dev/null || cat "$target"
          exit 0
        fi
        for p in '\(safeName)' /etc/nginx/sites-enabled/'\(safeName)' /etc/nginx/sites-available/'\(safeName)' /etc/nginx/conf.d/'\(safeName)' /etc/nginx/'\(safeName)'; do
          if [ -f "$p" ]; then
            echo "PATH=$p"
            echo '---'
            cat "$p" 2>/dev/null || sudo -n cat "$p" 2>/dev/null || cat "$p"
            exit 0
          fi
        done
        echo 'PATH='
        echo '---'
        echo "File not found: \(safeName)"
        exit 1
        """
        let result = await execAllowFail(script, timeout: 10)
        let text = result.stdout
        guard let range = text.range(of: "---") else {
            let err = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw RemoteError.failed(err.isEmpty ? "Could not read site \(name)" : err)
        }
        let header = String(text[..<range.lowerBound])
        let pathResult = header.split(separator: "\n").first(where: { $0.hasPrefix("PATH=") })
            .map { String($0.dropFirst(5)).trimmingCharacters(in: .whitespaces) } ?? ""
        let content = String(text[range.upperBound...]).trimmingCharacters(in: .newlines)
        if result.status != 0 { throw RemoteError.failed(content.isEmpty ? "File not found" : content) }
        return (pathResult, content)
    }

    func saveNginxSite(name: String, path: String? = nil, content: String, reload: Bool) async throws -> String {
        let safeName = name.replacingOccurrences(of: "'", with: "'\\''")
        let safePath = (path ?? "").replacingOccurrences(of: "'", with: "'\\''")
        let b64 = Data(content.utf8).base64EncodedString()
        let script = """
        set +e

        # 1. Determine destination path
        dest='\(safePath)'
        if [ -z "$dest" ] || [ "$dest" = "/etc/nginx/sites-available" ] || [ "$dest" = "/etc/nginx/sites-enabled" ]; then
          if [ -f "/etc/nginx/sites-available/'\(safeName)'" ]; then
            dest="/etc/nginx/sites-available/'\(safeName)'"
          elif [ -f "/etc/nginx/sites-enabled/'\(safeName)'" ]; then
            dest="/etc/nginx/sites-enabled/'\(safeName)'"
          elif [ -f "/etc/nginx/conf.d/'\(safeName)'" ]; then
            dest="/etc/nginx/conf.d/'\(safeName)'"
          elif [ -f "/etc/nginx/'\(safeName)'" ]; then
            dest="/etc/nginx/'\(safeName)'"
          elif [ -d /etc/nginx/sites-available ]; then
            dest="/etc/nginx/sites-available/'\(safeName)'"
          elif [ -d /etc/nginx/conf.d ]; then
            dest="/etc/nginx/conf.d/'\(safeName)'"
          else
            dest="/etc/nginx/'\(safeName)'"
          fi
        fi

        # 2. Resolve symlink if destination is a symlink
        if [ -L "$dest" ]; then
          real_dest="$(readlink -f "$dest" 2>/dev/null || realpath "$dest" 2>/dev/null || echo "$dest")"
        else
          real_dest="$dest"
        fi

        dest_dir="$(dirname "$real_dest")"
        mkdir -p "$dest_dir" 2>/dev/null || sudo -n mkdir -p "$dest_dir" 2>/dev/null || true

        # 3. Create backup in /tmp
        tmp="/tmp/sctl_nginx_$$.tmp"
        bak="/tmp/sctl_nginx_bak_$$.tmp"
        if [ -f "$real_dest" ]; then
          cp -a "$real_dest" "$bak" 2>/dev/null || sudo -n cp -a "$real_dest" "$bak" 2>/dev/null || true
        fi

        # 4. Decode content to temporary file
        if ! (printf '%s' '\(b64)' | base64 -d > "$tmp" 2>/dev/null); then
          rm -f "$bak" 2>/dev/null || sudo -n rm -f "$bak" 2>/dev/null || true
          echo "Error: Failed to decode base64 configuration data"
          exit 1
        fi

        # 5. Write to real_dest (try direct, then sudo -n)
        write_ok=0
        if cp "$tmp" "$real_dest" 2>/dev/null; then
          write_ok=1
        elif sudo -n cp "$tmp" "$real_dest" 2>/dev/null; then
          write_ok=1
        fi
        rm -f "$tmp" 2>/dev/null || sudo -n rm -f "$tmp" 2>/dev/null || true

        if [ $write_ok -ne 1 ]; then
          rm -f "$bak" 2>/dev/null || sudo -n rm -f "$bak" 2>/dev/null || true
          echo "Permission denied: unable to write to $real_dest (root or sudo privilege required)"
          exit 1
        fi

        # 6. If real_dest is in sites-available and sites-enabled exists as regular file, keep sites-enabled in sync
        if [ "$real_dest" = "/etc/nginx/sites-available/'\(safeName)'" ] && [ -f "/etc/nginx/sites-enabled/'\(safeName)'" ] && [ ! -L "/etc/nginx/sites-enabled/'\(safeName)'" ]; then
          cp "$real_dest" "/etc/nginx/sites-enabled/'\(safeName)'" 2>/dev/null || sudo -n cp "$real_dest" "/etc/nginx/sites-enabled/'\(safeName)'" 2>/dev/null || true
        fi

        # 7. Test configuration syntax
        test_out=$(nginx -t 2>&1 || sudo -n nginx -t 2>&1)
        test_st=$?
        if [ $test_st -ne 0 ]; then
          # Syntax error! Restore backup
          if [ -f "$bak" ]; then
            cp "$bak" "$real_dest" 2>/dev/null || sudo -n cp "$bak" "$real_dest" 2>/dev/null || true
            rm -f "$bak" 2>/dev/null || sudo -n rm -f "$bak" 2>/dev/null || true
          fi
          echo "Nginx configuration test failed:"
          echo "$test_out"
          exit $test_st
        fi

        rm -f "$bak" 2>/dev/null || sudo -n rm -f "$bak" 2>/dev/null || true

        # 8. Reload if requested
        if [ "\(reload ? "1" : "0")" = "1" ]; then
          reload_out=$(nginx -s reload 2>&1 || sudo -n nginx -s reload 2>&1 || systemctl reload nginx 2>&1 || sudo -n systemctl reload nginx 2>&1)
          reload_st=$?
          if [ $reload_st -ne 0 ]; then
            echo "Saved, but Nginx reload failed: $reload_out"
            exit $reload_st
          fi
          echo "Saved & Nginx reloaded successfully"
        else
          echo "Saved successfully (\(safeName))"
        fi
        exit 0
        """
        let result = await execAllowFail(script, timeout: 20)
        let msg = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 {
            throw RemoteError.failed(msg.isEmpty ? "Save failed" : msg)
        }
        return msg.isEmpty ? "Saved \(name)" : msg
    }

    func toggleNginxSite(name: String, enable: Bool) async throws -> String {
        let safe = name.replacingOccurrences(of: "'", with: "'\\''")
        let script = enable ? """
        set +e
        if [ -f "/etc/nginx/sites-available/'\(safe)'" ]; then
          ln -sf "/etc/nginx/sites-available/'\(safe)'" "/etc/nginx/sites-enabled/'\(safe)'" 2>/dev/null || sudo -n ln -sf "/etc/nginx/sites-available/'\(safe)'" "/etc/nginx/sites-enabled/'\(safe)'"
          if [ $? -ne 0 ]; then
            echo "Failed to enable site in /etc/nginx/sites-enabled (sudo required)"
            exit 1
          fi
        fi
        test_out=$(nginx -t 2>&1 || sudo -n nginx -t 2>&1)
        if [ $? -ne 0 ]; then
          echo "Nginx test failed:"
          echo "$test_out"
          exit 1
        fi
        nginx -s reload 2>&1 || sudo -n nginx -s reload 2>&1 || systemctl reload nginx 2>&1 || sudo -n systemctl reload nginx 2>&1
        """ : """
        set +e
        rm -f "/etc/nginx/sites-enabled/'\(safe)'" 2>/dev/null || sudo -n rm -f "/etc/nginx/sites-enabled/'\(safe)'"
        if [ $? -ne 0 ]; then
          echo "Failed to disable site in /etc/nginx/sites-enabled (sudo required)"
          exit 1
        fi
        nginx -s reload 2>&1 || sudo -n nginx -s reload 2>&1 || systemctl reload nginx 2>&1 || sudo -n systemctl reload nginx 2>&1
        """
        let result = await execAllowFail(script, timeout: 15)
        let msg = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(msg.isEmpty ? "Failed to toggle site" : msg) }
        return enable ? "Enabled \(name)" : "Disabled \(name)"
    }

    func deleteNginxSite(name: String) async throws -> String {
        let safe = name.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        rm -f "/etc/nginx/sites-enabled/'\(safe)'" "/etc/nginx/sites-available/'\(safe)'" "/etc/nginx/conf.d/'\(safe)'" 2>/dev/null || sudo -n rm -f "/etc/nginx/sites-enabled/'\(safe)'" "/etc/nginx/sites-available/'\(safe)'" "/etc/nginx/conf.d/'\(safe)'"
        nginx -t 2>&1 || sudo -n nginx -t 2>&1
        nginx -s reload 2>&1 || sudo -n nginx -s reload 2>&1 || systemctl reload nginx 2>&1 || sudo -n systemctl reload nginx 2>&1
        """
        let result = await execAllowFail(script, timeout: 15)
        let msg = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(msg.isEmpty ? "Failed to delete site" : msg) }
        return "Deleted site \(name)"
    }

    func issueNginxSSL(domain: String, email: String) async throws -> String {
        let safeDom = domain.replacingOccurrences(of: "'", with: "'\\''")
        let safeMail = email.replacingOccurrences(of: "'", with: "'\\''")
        let mailFlag = safeMail.isEmpty ? "--register-unsafely-without-email" : "-m '\(safeMail)'"
        let script = """
        certbot --nginx -d '\(safeDom)' \(mailFlag) --non-interactive --agree-tos 2>&1 || sudo -n certbot --nginx -d '\(safeDom)' \(mailFlag) --non-interactive --agree-tos 2>&1
        """
        let result = await execAllowFail(script, timeout: 60)
        let msg = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(msg.isEmpty ? "Certbot execution failed" : msg) }
        return msg
    }

    func fetchWebStackStatus() async -> (nginxInstalled: Bool, nginxRunning: Bool, certbotInstalled: Bool) {
        let script = """
        NGINX_INST=0
        NGINX_RUN=0
        CERT_INST=0
        command -v nginx >/dev/null 2>&1 && NGINX_INST=1
        pgrep -x nginx >/dev/null 2>&1 && NGINX_RUN=1
        command -v certbot >/dev/null 2>&1 && CERT_INST=1
        echo "NGINX=$NGINX_INST:$NGINX_RUN:$CERT_INST"
        """
        let res = await execAllowFail(script, timeout: 8)
        let line = res.stdout.split(separator: "\n").first(where: { $0.hasPrefix("NGINX=") }).map(String.init) ?? ""
        let parts = line.replacingOccurrences(of: "NGINX=", with: "").split(separator: ":").map(String.init)
        guard parts.count == 3 else { return (false, false, false) }
        return (parts[0] == "1", parts[1] == "1", parts[2] == "1")
    }

    func fetchServerSSLCerts() async -> [ServerSSLCertPair] {
        let script = """
        python3 - <<'PY' 2>/dev/null || sudo -n python3 - <<'PY' 2>/dev/null
        import os, json
        certs = []
        le_root = "/etc/letsencrypt/live"
        if os.path.isdir(le_root):
            try:
                for d in sorted(os.listdir(le_root)):
                    dp = os.path.join(le_root, d)
                    if not os.path.isdir(dp):
                        continue
                    cert = os.path.join(dp, "fullchain.pem")
                    key = os.path.join(dp, "privkey.pem")
                    if os.path.exists(cert) and os.path.exists(key):
                        certs.append({"domain": d, "source": "letsencrypt", "certPath": cert, "keyPath": key})
            except Exception:
                pass
        ssl_root = "/etc/nginx/ssl"
        if os.path.isdir(ssl_root):
            try:
                for root, dirs, files in os.walk(ssl_root):
                    cert_f = next((f for f in ("fullchain.pem", "cert.pem", "certificate.pem", "server.crt", "origin.pem") if f in files), None)
                    key_f = next((f for f in ("privkey.pem", "key.pem", "private.key", "server.key", "origin.key") if f in files), None)
                    if not cert_f:
                        cert_f = next((f for f in files if f.endswith(".crt") or f.endswith(".pem") and "key" not in f.lower()), None)
                    if not key_f:
                        key_f = next((f for f in files if f.endswith(".key") or ("key" in f.lower() and f.endswith(".pem"))), None)
                    if cert_f and key_f:
                        dom = os.path.basename(root) if root != ssl_root else cert_f
                        certs.append({"domain": dom, "source": "nginx", "certPath": os.path.join(root, cert_f), "keyPath": os.path.join(root, key_f)})
            except Exception:
                pass
        print(json.dumps(certs))
        PY
        """
        let res = await execAllowFail(script, timeout: 10)
        guard let line = res.stdout.split(separator: "\n").last(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("[") }),
              let data = String(line).data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return arr.compactMap { row in
            guard let dom = row["domain"] as? String,
                  let cert = row["certPath"] as? String,
                  let key = row["keyPath"] as? String else { return nil }
            let src = (row["source"] as? String) ?? "nginx"
            return ServerSSLCertPair(domain: dom, source: src, certPath: cert, keyPath: key)
        }
    }

    func fetchNginxLogs(lines: Int = 100) async throws -> (access: String, error: String) {
        let script = """
        echo "===ACCESS==="
        tail -n \(lines) /var/log/nginx/access.log 2>/dev/null || sudo -n tail -n \(lines) /var/log/nginx/access.log 2>/dev/null
        echo "===ERROR==="
        tail -n \(lines) /var/log/nginx/error.log 2>/dev/null || sudo -n tail -n \(lines) /var/log/nginx/error.log 2>/dev/null
        """
        let result = await execAllowFail(script, timeout: 10)
        let text = result.stdout
        let accessPart = text.components(separatedBy: "===ERROR===").first?.replacingOccurrences(of: "===ACCESS===", with: "").trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let errorPart = text.components(separatedBy: "===ERROR===").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (accessPart, errorPart)
    }

    func browseProjectsFast(root: String, path: String) async throws -> (parent: String?, entries: [ProjectEntry]) {
        let rootSafe = root.replacingOccurrences(of: "'", with: "'\\''")
        let pathSafe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        ROOT='\(rootSafe)'
        REL='\(pathSafe)'
        ROOT=${ROOT%/}
        if [ -n "$REL" ]; then DIR="$ROOT/$REL"; else DIR="$ROOT"; fi
        if [ ! -d "$DIR" ]; then echo 'ERR=not a directory'; exit 1; fi
        python3 - "$DIR" "$REL" "$ROOT" << 'PY'
        import os, sys, json
        dirpath, rel, root = sys.argv[1], sys.argv[2], sys.argv[3]

        def fast_git_branch(p):
            hf = os.path.join(p, ".git", "HEAD")
            if os.path.isfile(hf):
                try:
                    txt = open(hf, "r", errors="ignore").read().strip()
                    if txt.startswith("ref: refs/heads/"):
                        return txt[16:]
                    if txt.startswith("ref: "):
                        return txt[5:]
                    if len(txt) >= 7:
                        return txt[:7]
                except Exception:
                    pass
            return ""

        def fast_git_remote(p):
            cf = os.path.join(p, ".git", "config")
            if os.path.isfile(cf):
                try:
                    in_origin = False
                    with open(cf, "r", errors="ignore") as f:
                        for raw in f:
                            line = raw.strip()
                            if line.startswith("["):
                                in_origin = (line.lower() == '[remote "origin"]')
                            elif in_origin and line.lower().startswith("url"):
                                pts = line.split("=", 1)
                                if len(pts) == 2:
                                    return pts[1].strip()
                except Exception:
                    pass
            return ""

        def detect_stack(p):
            pkgp = os.path.join(p, "package.json")
            compose = any(os.path.isfile(os.path.join(p, f)) for f in ("docker-compose.yml","docker-compose.yaml","compose.yml","compose.yaml"))
            if not os.path.isfile(pkgp):
                if compose: return "docker", "docker"
                if os.path.isfile(os.path.join(p,"index.html")) or os.path.isfile(os.path.join(p,"dist","index.html")):
                    return "static", "static"
                return "unknown", "static"
            try:
                pkg = json.load(open(pkgp))
            except Exception:
                return "node", "pm2"
            deps = {}
            deps.update(pkg.get("dependencies") or {})
            deps.update(pkg.get("devDependencies") or {})
            scripts = pkg.get("scripts") or {}
            build = str(scripts.get("build") or "")
            has_server = any(k in deps for k in ("express","fastify","koa","hapi","moleculer"))
            if "next" in deps: return "next", "pm2"
            if "@nestjs/core" in deps: return "nestjs", "pm2"
            if "vite" in deps or "@vitejs/plugin-react" in deps or "react-scripts" in deps or "vite" in build or "vite" in str(scripts.get("dev") or ""):
                return "react", "static"
            if (any(k in deps for k in ("react","react-dom","vue","svelte")) and not has_server):
                return "react", "static"
            if has_server: return "node", "pm2"
            if any(k in deps for k in ("react","react-dom","vue","svelte")): return "react", "static"
            if scripts.get("start") and (scripts.get("build") or scripts.get("start:prod")): return "node", "pm2"
            if scripts.get("build") and not scripts.get("start"): return "react", "static"
            return "node", "pm2"

        SETTINGS = {}
        try:
            sp = "/var/www/serverLogs/projects.json"
            if os.path.isfile(sp):
                SETTINGS = json.load(open(sp)) or {}
        except Exception:
            SETTINGS = {}
        if not isinstance(SETTINGS, dict):
            SETTINGS = {}

        entries = []
        try:
            names = sorted(os.listdir(dirpath))
        except Exception as e:
            print(json.dumps({"error": str(e)}))
            sys.exit(1)

        for name in names:
            if name.startswith('.') and name != '.git':
                continue
            p = os.path.join(dirpath, name)
            if not os.path.isdir(p):
                continue
            rel_p = name if not rel else rel.rstrip('/') + '/' + name
            gid = rel_p.replace('/', '--')
            gitdir = os.path.join(p, '.git')
            is_git = os.path.isdir(gitdir) or os.path.isfile(gitdir)
            pkgp = os.path.join(p, "package.json")
            compose = any(os.path.isfile(os.path.join(p, f)) for f in ("docker-compose.yml","docker-compose.yaml","compose.yml","compose.yaml"))
            stt_file = os.path.join(p, ".stt-project.json")
            local_meta = {}
            if os.path.isfile(stt_file):
                try:
                    local_meta = json.load(open(stt_file)) or {}
                except Exception:
                    local_meta = {}
            settings = dict(SETTINGS.get(gid) or SETTINGS.get(name) or {})
            if isinstance(local_meta, dict):
                settings.update(local_meta)

            is_project = is_git or os.path.isfile(pkgp) or compose or bool(settings) or os.path.isfile(stt_file)
            if is_project:
                branch = fast_git_branch(p) if is_git else ""
                remote = fast_git_remote(p) if is_git else ""
                stack, typ = detect_stack(p)
                if settings.get("runtime") in ("pm2","docker","static"):
                    typ = settings["runtime"]
                pm2_target = settings.get("pm2Target") or ""
                entries.append({"id": gid, "name": name, "kind": "project", "type": typ, "stack": stack, "path": p, "relativePath": rel_p, "branch": branch, "remote": remote, "status": "unknown", "childCount": 0, "pm2Target": pm2_target, "updatedAt": "", "storageBytes": 0})
            else:
                entries.append({"id": gid, "name": name, "kind": "folder", "type": "folder", "path": p, "relativePath": rel_p, "branch": "", "remote": "", "status": "running", "childCount": 0, "storageBytes": 0})
        print(json.dumps(entries))
        PY
        """
        let result = await execAllowFail(script, timeout: 15)
        if result.status != 0 {
            throw RemoteError.failed([result.stderr, result.stdout].joined(separator: "\n"))
        }
        return try parseProjectsListResult(result.stdout, path: path)
    }

    func fetchProjectDetails(root: String, path: String) async -> [String: ProjectBackgroundDetails] {
        let rootSafe = root.replacingOccurrences(of: "'", with: "'\\''")
        let pathSafe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        ROOT='\(rootSafe)'
        REL='\(pathSafe)'
        ROOT=${ROOT%/}
        if [ -n "$REL" ]; then DIR="$ROOT/$REL"; else DIR="$ROOT"; fi
        if [ ! -d "$DIR" ]; then exit 0; fi
        python3 - "$DIR" "$REL" << 'PY' 2>/dev/null || true
        import os, sys, json, subprocess
        from concurrent.futures import ThreadPoolExecutor

        dirpath, rel = sys.argv[1], sys.argv[2]
        skip = {"node_modules",".git","dist","build","vendor",".next","coverage","__pycache__",".cache","tmp","temp","logs",".turbo",".venv","venv","serverLogs"}

        try:
            names = sorted(os.listdir(dirpath))
        except Exception:
            sys.exit(0)

        targets = []
        for name in names:
            if name.startswith('.') and name != '.git':
                continue
            p = os.path.join(dirpath, name)
            if os.path.isdir(p):
                rel_p = name if not rel else rel.rstrip('/') + '/' + name
                gid = rel_p.replace('/', '--')
                targets.append((gid, p))

        def git(cmd, cwd):
            try:
                return subprocess.check_output(["git","-C",cwd]+cmd, stderr=subprocess.DEVNULL, timeout=3, text=True).strip()
            except Exception:
                return ""

        def inspect_one(item):
            gid, p = item
            storage = 0
            try:
                out = subprocess.check_output(["du", "-sk", p], stderr=subprocess.DEVNULL, timeout=5, text=True)
                storage = int(out.split()[0]) * 1024
            except Exception:
                storage = 0

            gitdir = os.path.join(p, '.git')
            is_git_file = os.path.isfile(gitdir)
            is_git = os.path.isdir(gitdir) or is_git_file
            pkgp = os.path.join(p, "package.json")
            compose = any(os.path.isfile(os.path.join(p, f)) for f in ("docker-compose.yml","docker-compose.yaml","compose.yml","compose.yaml"))
            stt_file = os.path.join(p, ".stt-project.json")
            is_project = is_git or os.path.isfile(pkgp) or compose or os.path.isfile(stt_file)

            child_count = 0
            branch = ""
            remote = ""
            if is_project:
                if is_git_file:
                    branch = git(["rev-parse","--abbrev-ref","HEAD"], p)
                    remote = git(["config","--get","remote.origin.url"], p)
            else:
                try:
                    child_count = len([x for x in os.listdir(p) if os.path.isdir(os.path.join(p, x)) and x not in skip])
                except Exception:
                    child_count = 0
            return (gid, {"storageBytes": storage, "childCount": child_count, "branch": branch, "remote": remote})

        out = {}
        with ThreadPoolExecutor(max_workers=4) as ex:
            for gid, info in ex.map(inspect_one, targets):
                out[gid] = info
        print(json.dumps(out))
        PY
        """
        let result = await execAllowFail(script, timeout: 25)
        guard result.status == 0,
              let jsonLine = result.stdout.split(separator: "\n").last(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }),
              let data = String(jsonLine).data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
            return [:]
        }
        var out: [String: ProjectBackgroundDetails] = [:]
        for (gid, row) in dict {
            let storage = (row["storageBytes"] as? Int64) ?? (row["storageBytes"] as? Int).map(Int64.init) ?? 0
            let child = (row["childCount"] as? Int) ?? 0
            let br = (row["branch"] as? String) ?? ""
            let rem = (row["remote"] as? String) ?? ""
            out[gid] = ProjectBackgroundDetails(storageBytes: storage, childCount: child, branch: br, remote: rem)
        }
        return out
    }

    private func parseProjectsListResult(_ stdout: String, path: String) throws -> (parent: String?, entries: [ProjectEntry]) {
        let jsonLine = stdout.split(separator: "\n").last(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("[") })
            .map(String.init) ?? stdout
        guard let data = jsonLine.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw RemoteError.parse("Could not list projects")
        }
        let parent: String?
        if path.isEmpty {
            parent = nil
        } else if let r = path.lastIndex(of: "/") {
            parent = String(path[..<r])
        } else {
            parent = ""
        }
        let entries: [ProjectEntry] = arr.map { row in
            ProjectEntry(
                id: String(describing: row["id"] ?? ""),
                name: String(describing: row["name"] ?? ""),
                kind: String(describing: row["kind"] ?? "folder"),
                type: String(describing: row["type"] ?? "folder"),
                path: String(describing: row["path"] ?? ""),
                relativePath: String(describing: row["relativePath"] ?? ""),
                branch: (row["branch"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                remote: (row["remote"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                status: String(describing: row["status"] ?? "unknown"),
                childCount: (row["childCount"] as? Int) ?? Int(String(describing: row["childCount"] ?? "0")) ?? 0,
                stack: String(describing: row["stack"] ?? "unknown"),
                pm2Target: (row["pm2Target"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                updatedAt: (row["updatedAt"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                storageBytes: (row["storageBytes"] as? Int64) ?? (row["storageBytes"] as? Int).map(Int64.init) ?? Int64(String(describing: row["storageBytes"] ?? "0"))
            )
        }
        return (parent, entries)
    }

    func browseProjects(root: String, path: String) async throws -> (parent: String?, entries: [ProjectEntry]) {
        async let fastTask = browseProjectsFast(root: root, path: path)
        async let detailsTask = fetchProjectDetails(root: root, path: path)
        var (parent, entries) = try await fastTask
        let details = await detailsTask
        for i in entries.indices {
            if let d = details[entries[i].id] {
                if d.storageBytes > 0 { entries[i].storageBytes = d.storageBytes }
                if entries[i].kind == "folder" { entries[i].childCount = d.childCount }
                if (entries[i].branch ?? "").isEmpty && !d.branch.isEmpty { entries[i].branch = d.branch }
                if (entries[i].remote ?? "").isEmpty && !d.remote.isEmpty { entries[i].remote = d.remote }
            }
        }
        return (parent, entries)
    }

    func inspectProject(path: String) async throws -> ProjectEntry {
        let pathSafe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        P='\(pathSafe)'
        P=${P%/}
        if [ ! -d "$P" ]; then echo 'ERR=not a directory'; exit 1; fi
        python3 - "$P" << 'PY'
import os, sys, json, subprocess
p = sys.argv[1]
name = os.path.basename(p)
gitdir = os.path.join(p, '.git')
is_git = os.path.isdir(gitdir) or os.path.isfile(gitdir)
def git(cmd):
    try:
        return subprocess.check_output(["git","-C",p]+cmd, stderr=subprocess.DEVNULL, timeout=4, text=True).strip()
    except Exception:
        return ""
branch = git(["rev-parse","--abbrev-ref","HEAD"]) if is_git else ""
if branch in ("HEAD", "origin") or branch.startswith("(HEAD"):
    branch = git(["describe", "--tags", "--exact-match"]) or git(["rev-parse", "--short", "HEAD"])
remote = git(["config","--get","remote.origin.url"]) if is_git else ""
updated_at = git(["log","-1","--format=%cI"]) if is_git else ""
pkgp = os.path.join(p, "package.json")
compose = any(os.path.isfile(os.path.join(p, f)) for f in ("docker-compose.yml","docker-compose.yaml","compose.yml","compose.yaml"))
stack = "node"
typ = "pm2"
if os.path.isfile(pkgp):
    try:
        pkg = json.load(open(pkgp))
        deps = {}
        deps.update(pkg.get("dependencies") or {})
        deps.update(pkg.get("devDependencies") or {})
        if "next" in deps: stack = "next"
        elif "@nestjs/core" in deps: stack = "nestjs"
        elif any(k in deps for k in ("vite","react","vue","svelte")): stack = "react"; typ = "static"
    except Exception:
        pass
elif compose:
    stack = "docker"
    typ = "docker"
SETTINGS = {}
try:
    sp = "/var/www/serverLogs/projects.json"
    if os.path.isfile(sp):
        SETTINGS = json.load(open(sp)) or {}
except Exception:
    pass
settings = dict(SETTINGS.get(name) or {})
stt_file = os.path.join(p, ".stt-project.json")
if os.path.isfile(stt_file):
    try:
        settings.update(json.load(open(stt_file)) or {})
    except Exception:
        pass
if settings.get("runtime") in ("pm2","docker","static"):
    typ = settings["runtime"]
pm2_target = settings.get("pm2Target") or ""
storage_bytes = 0
try:
    out = subprocess.check_output(["du", "-sk", p], stderr=subprocess.DEVNULL, timeout=2, text=True)
    storage_bytes = int(out.split()[0]) * 1024
except Exception:
    pass
entry = {
    "id": name,
    "name": name,
    "kind": "project",
    "type": typ,
    "stack": stack,
    "path": p,
    "relativePath": name,
    "branch": branch,
    "remote": remote,
    "status": "running",
    "childCount": 0,
    "pm2Target": pm2_target,
    "updatedAt": updated_at,
    "storageBytes": storage_bytes
}
print(json.dumps(entry))
PY
"""
        let result = await execAllowFail(script, timeout: 10)
        guard result.status == 0,
              let jsonLine = result.stdout.split(separator: "\n").last(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }),
              let data = String(jsonLine).data(using: .utf8),
              let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RemoteError.failed("Could not inspect project at \(path)")
        }
        return ProjectEntry(
            id: String(describing: row["id"] ?? ""),
            name: String(describing: row["name"] ?? ""),
            kind: String(describing: row["kind"] ?? "project"),
            type: String(describing: row["type"] ?? "pm2"),
            path: String(describing: row["path"] ?? ""),
            relativePath: String(describing: row["relativePath"] ?? ""),
            branch: (row["branch"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            remote: (row["remote"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            status: String(describing: row["status"] ?? "running"),
            childCount: (row["childCount"] as? Int) ?? Int(String(describing: row["childCount"] ?? "0")) ?? 0,
            stack: String(describing: row["stack"] ?? "node"),
            pm2Target: (row["pm2Target"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            updatedAt: (row["updatedAt"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            storageBytes: (row["storageBytes"] as? Int64) ?? (row["storageBytes"] as? Int).map(Int64.init) ?? Int64(String(describing: row["storageBytes"] ?? "0"))
        )
    }

    static func cleanBranchName(_ raw: String) -> String? {
        var b = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if b.isEmpty { return nil }
        if b.hasPrefix("* ") {
            b = String(b.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        // Reject symbolic pointers (e.g., "origin/HEAD -> origin/main" or "HEAD -> origin/main")
        if b.contains("->") {
            return nil
        }
        // Reject detached head or detached commit markers
        if b == "HEAD" || b == "origin" || b.hasPrefix("(HEAD") || b.hasPrefix("(no branch") {
            return nil
        }

        // Strip refs/heads/ for local branches
        if b.hasPrefix("refs/heads/") {
            b = String(b.dropFirst("refs/heads/".count))
        } else if b.hasPrefix("refs/remotes/") {
            // Strip refs/remotes/<remote_name>/
            let remPath = String(b.dropFirst("refs/remotes/".count))
            let parts = remPath.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
            if parts.count == 2 {
                b = String(parts[1])
            } else {
                return nil
            }
        } else if b.hasPrefix("remotes/") {
            // Strip remotes/<remote_name>/
            let remPath = String(b.dropFirst("remotes/".count))
            let parts = remPath.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
            if parts.count == 2 {
                b = String(parts[1])
            } else {
                return nil
            }
        } else if b.hasPrefix("origin/") {
            b = String(b.dropFirst("origin/".count))
        }

        b = b.trimmingCharacters(in: .whitespacesAndNewlines)

        // Filter out any leftover fake or symbolic refs
        if b.isEmpty || b == "HEAD" || b == "origin" || b.hasSuffix("/HEAD") || b.hasPrefix("(HEAD") || b.contains(" ") {
            return nil
        }
        return b
    }

    func fetchGitBranches(path: String) async throws -> (current: String, branches: [String]) {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        cd '\(safe)' || exit 1
        git fetch --prune >/dev/null 2>&1 || true
        CURRENT=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
        echo "CURRENT=$CURRENT"
        echo "===BRANCHES==="
        git for-each-ref --format='%(refname)' refs/heads refs/remotes 2>/dev/null || git branch -a 2>/dev/null
        """
        let result = await execAllowFail(script, timeout: 20)
        let out = result.stdout
        var current = ""
        var branches: [String] = []

        let lines = out.components(separatedBy: CharacterSet.newlines)
        var inBranches = false
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("CURRENT=") {
                current = String(line.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if line == "===BRANCHES===" {
                inBranches = true
            } else if inBranches && !line.isEmpty {
                if let b = Self.cleanBranchName(line) {
                    if !branches.contains(b) {
                        branches.append(b)
                    }
                }
            }
        }

        if current == "HEAD" || current == "origin" || current.hasPrefix("(HEAD") {
            current = ""
        }
        if !current.isEmpty && !branches.contains(current) {
            branches.insert(current, at: 0)
        }
        return (current, branches)
    }

    func switchGitBranch(path: String, branch: String) async throws -> String {
        let safePath = path.replacingOccurrences(of: "'", with: "'\\''")
        let safeBranch = branch.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        cd '\(safePath)' || exit 1
        OUT=$(git checkout '\(safeBranch)' 2>&1)
        ST=$?
        if [ $ST -ne 0 ]; then
          OUT=$(git switch '\(safeBranch)' 2>&1)
          ST=$?
        fi
        if [ $ST -ne 0 ]; then
          OUT=$(git checkout -B '\(safeBranch)' 'origin/\(safeBranch)' 2>&1)
          ST=$?
        fi
        echo "$OUT"
        exit $ST
        """
        let result = await execAllowFail(script, timeout: 20)
        let out = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 {
            throw RemoteError.failed(out.isEmpty ? "Failed to switch branch to \(branch)" : out)
        }
        return out
    }

    func saveProjectMeta(id: String, path: String? = nil, pm2Target: String?, runtime: String?) async throws {
        let idSafe = id.replacingOccurrences(of: "'", with: "'\\''")
        let pathSafe = (path ?? "").replacingOccurrences(of: "'", with: "'\\''")
        let pm2 = (pm2Target ?? "").replacingOccurrences(of: "'", with: "'\\''")
        let rt = (runtime ?? "").replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        mkdir -p /var/www/serverLogs
        python3 - '\(idSafe)' '\(pm2)' '\(rt)' '\(pathSafe)' <<'PY'
        import json, os, sys, datetime
        pid, tgt, rt, proj_path = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] if len(sys.argv) > 4 else ""
        p = "/var/www/serverLogs/projects.json"
        data = {}
        if os.path.isfile(p):
            try:
                with open(p, "r") as f:
                    data = json.load(f)
            except Exception:
                data = {}
        if not isinstance(data, dict):
            data = {}
        row = data.get(pid) or {}
        if tgt:
            row["pm2Target"] = tgt
        if rt:
            row["runtime"] = rt
        now_iso = datetime.datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ")
        row["updatedAt"] = now_iso
        data[pid] = row
        folder_name = pid.split("--")[-1]
        if folder_name and folder_name != pid:
            data[folder_name] = row
        try:
            with open(p, "w") as f:
                json.dump(data, f, indent=2)
        except Exception as e:
            print("Failed writing central projects.json:", e, file=sys.stderr)

        if proj_path and os.path.isdir(proj_path):
            stt_p = os.path.join(proj_path, ".stt-project.json")
            lmeta = {}
            if os.path.isfile(stt_p):
                try:
                    with open(stt_p, "r") as f:
                        lmeta = json.load(f) or {}
                except Exception:
                    lmeta = {}
            if tgt:
                lmeta["pm2Target"] = tgt
            if rt:
                lmeta["runtime"] = rt
            lmeta["updatedAt"] = now_iso
            try:
                with open(stt_p, "w") as f:
                    json.dump(lmeta, f, indent=2)
            except Exception as e:
                print("Failed writing local .stt-project.json:", e, file=sys.stderr)
        print("ok")
        PY
        """
        let result = await execAllowFail(script, timeout: 15)
        if result.status != 0 {
            throw RemoteError.failed({
                let m = [result.stderr, result.stdout].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return m.isEmpty ? "Could not save project metadata" : m
            }())
        }
    }

    func deleteProject(path: String, id: String, projectsRoot: String) async throws {
        let rootSafe = projectsRoot.replacingOccurrences(of: "'", with: "'\\''")
        let pathSafe = path.replacingOccurrences(of: "'", with: "'\\''")
        let idSafe = id.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        python3 - '\(rootSafe)' '\(pathSafe)' '\(idSafe)' <<'PY'
        import json, os, shutil, sys
        root, path, pid = sys.argv[1], sys.argv[2], sys.argv[3]
        root = os.path.realpath(root)
        path = os.path.realpath(path)
        unsafe = {"/", "/var", "/home", "/usr", "/etc", "/opt", "/root", "/bin", "/sbin", "/lib", "/boot", "/dev", "/proc", "/sys", "/tmp"}
        if not root or root in unsafe:
            print("Refusing to delete from an unsafe projects root")
            sys.exit(1)
        try:
            inside = os.path.commonpath([root, path]) == root
        except ValueError:
            inside = False
        if not inside or path == root:
            print("Path is outside the projects root" if path != root else "Refusing to delete the projects root")
            sys.exit(1)
        if not os.path.isdir(path):
            print("Not a directory: " + path)
            sys.exit(1)
        shutil.rmtree(path)
        print("removed " + path)
        meta = "/var/www/serverLogs/projects.json"
        if os.path.isfile(meta):
            try:
                with open(meta, "r") as f:
                    data = json.load(f)
            except Exception:
                data = {}
            if isinstance(data, dict):
                data.pop(pid, None)
                name = os.path.basename(path)
                data.pop(name, None)
                with open(meta, "w") as f:
                    json.dump(data, f, indent=2)
                print("cleared project meta")
        PY
        """
        let result = await execAllowFail(script, timeout: 60)
        let msg = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(msg.isEmpty ? "Could not delete project" : msg) }
    }

    func readTextFile(_ path: String, maxBytes: Int = 800_000) async throws -> String {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let result = await execAllowFail(
            "python3 -c 'import sys; p=sys.argv[1]; n=int(sys.argv[2]); sys.stdout.write(open(p,\"rb\").read()[:n].decode(\"utf-8\",\"replace\"))' '\(safe)' '\(maxBytes)'",
            timeout: 20
        )
        if result.status != 0 {
            throw RemoteError.failed(result.stderr.isEmpty ? "Could not read file" : result.stderr)
        }
        return result.stdout
    }

    func writeTextFile(_ path: String, content: String) async throws {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let b64 = Data(content.utf8).base64EncodedString()
        let result = await execAllowFail("echo \(b64) | base64 -d > '\(safe)'", timeout: 20)
        if result.status != 0 {
            throw RemoteError.failed(result.stderr.isEmpty ? "Could not write file" : result.stderr)
        }
    }

    func gitPullCommand(path: String, githubToken: String? = nil) -> String {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        return """
        set +e
        cd '\(safe)' || exit 1
        \(Self.gitPrelude(token: githubToken))
        echo "== git pull =="
        echo "path: $(pwd)"
        do_git_pull
        ST=$?
        if [ $ST -ne 0 ]; then
          echo "git pull failed (exit $ST)"
          if [ -z "$GH_TOKEN" ]; then
            echo "If this is a private repo, add a GitHub token in Settings."
          fi
        fi
        exit $ST
        """
    }

    func gitPushCommand(path: String, githubToken: String? = nil) -> String {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        return """
        set +e
        cd '\(safe)' || exit 1
        \(Self.gitPrelude(token: githubToken))
        echo "== git push =="
        echo "path: $(pwd)"
        do_git_push
        ST=$?
        if [ $ST -ne 0 ]; then
          echo "git push failed (exit $ST)"
          if [ -z "$GH_TOKEN" ]; then
            echo "If this is a private repo, add a GitHub token in Settings."
          fi
        fi
        exit $ST
        """
    }

    func deployCommand(path: String, stack: String, pm2Target: String?, githubToken: String? = nil) -> String {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let st = stack.lowercased()
        let needsBuild = st == "react" || st == "next" || st == "static"
        let maybeBuild = st == "node" || st == "nestjs"
        let needsPm2 = st == "next" || st == "node" || st == "nestjs"
        let pm2 = (pm2Target ?? "").replacingOccurrences(of: "'", with: "'\\''")

        var script = """
        set +e
        cd '\(safe)' || exit 1
        \(Self.gitPrelude(token: githubToken))
        echo "== git pull =="
        echo "path: $(pwd)"
        echo "stack: \(st)"
        PKG_BEFORE=$(pkg_fingerprint)
        do_git_pull
        ST=$?
        if [ $ST -ne 0 ]; then
          echo "git pull failed (exit $ST)"
          if [ -z "$GH_TOKEN" ]; then
            echo "If this is a private repo, add a GitHub token in Settings."
          fi
          exit $ST
        fi
        PKG_AFTER=$(pkg_fingerprint)
        if [ -f package.json ]; then
          if [ "$PKG_BEFORE" != "$PKG_AFTER" ]; then
            echo "== npm install =="
            run_live npm install --no-audit --no-fund
            ST=$?
            [ $ST -eq 0 ] || exit $ST
          else
            echo "== npm install == skipped (lockfile unchanged)"
          fi
        fi
        """

        if needsBuild || maybeBuild {
            script.appendBash("""
            if grep -q '"build"' package.json 2>/dev/null; then
              echo "== npm run build =="
              run_live npm run build
              ST=$?
              [ $ST -eq 0 ] || exit $ST
            else
              echo "== npm run build == skipped (no build script)"
            fi
            """)
        }

        if needsPm2 {
            if pm2.isEmpty {
                script.appendBash("""
                echo "NEEDS_PM2_TARGET=1"
                echo "No PM2 process linked. Choose one — it will be saved in /var/www/serverLogs."
                exit 78
                """)
            } else {
                script.appendBash("""
                echo "== pm2 restart \(pm2) =="
                run_pm2 restart '\(pm2)' --update-env
                ST=$?
                [ $ST -eq 0 ] || exit $ST
                """)
            }
        }

        script += "\necho DONE\n"
        return script
    }

    func checkGitConflicts(path: String) async throws -> MergeConflictInfo {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        cd '\(safe)' || exit 1
        conflicts=$(git diff --name-only --diff-filter=U 2>/dev/null)
        status=$(git status --porcelain 2>/dev/null)
        is_merge=$(test -f .git/MERGE_HEAD && echo "yes" || echo "no")
        echo "MERGE_STATE=$is_merge"
        echo "=== CONFLICT_FILES ==="
        echo "$conflicts"
        echo "=== RAW_STATUS ==="
        echo "$status"
        """
        let res = await execAllowFail(script, timeout: 15)
        let out = res.stdout + "\n" + res.stderr
        var files: [String] = []
        var inFiles = false
        for line in out.split(separator: "\n") {
            if line == "=== CONFLICT_FILES ===" { inFiles = true; continue }
            if line == "=== RAW_STATUS ===" { inFiles = false; continue }
            if inFiles {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { files.append(trimmed) }
            }
        }
        let hasMergeState = out.contains("MERGE_STATE=yes") || !files.isEmpty
        return MergeConflictInfo(hasConflicts: hasMergeState, conflictedFiles: files, rawOutput: out)
    }

    func resolveGitConflict(path: String, strategy: ConflictStrategy) async throws -> String {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script: String
        switch strategy {
        case .acceptTheirs:
            script = """
            set +e
            cd '\(safe)' || exit 1
            git checkout --theirs .
            git add -A
            git commit -m "Resolved merge conflicts (accepted remote theirs)" 2>&1
            exit $?
            """
        case .acceptOurs:
            script = """
            set +e
            cd '\(safe)' || exit 1
            git checkout --ours .
            git add -A
            git commit -m "Resolved merge conflicts (accepted local ours)" 2>&1
            exit $?
            """
        case .stashAndPull:
            script = """
            set +e
            cd '\(safe)' || exit 1
            git merge --abort 2>/dev/null
            git stash 2>&1
            git pull --ff-only 2>&1
            git stash pop 2>&1
            exit $?
            """
        case .abort:
            script = """
            set +e
            cd '\(safe)' || exit 1
            git merge --abort 2>&1
            exit $?
            """
        }
        let res = await execAllowFail(script, timeout: 30)
        let msg = [res.stdout, res.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if res.status != 0 { throw RemoteError.failed(msg.isEmpty ? "Failed to resolve merge conflict" : msg) }
        return msg
    }

    func fetchGitCommitHistory(path: String, limit: Int = 15) async throws -> [GitCommit] {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        set +e
        cd '\(safe)' || exit 1
        git log -n \(limit) --format='%H|%h|%an|%cr|%s' 2>/dev/null
        """
        let res = await execAllowFail(script, timeout: 15)
        guard res.status == 0 else { return [] }
        let headScript = "cd '\(safe)' && git rev-parse HEAD 2>/dev/null"
        let headRes = await execAllowFail(headScript, timeout: 10)
        let currentHead = headRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        var commits: [GitCommit] = []
        for line in res.stdout.split(separator: "\n") {
            let parts = line.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            if parts.count >= 5 {
                let fullHash = parts[0]
                commits.append(GitCommit(
                    hash: fullHash,
                    shortHash: parts[1],
                    author: parts[2],
                    date: parts[3],
                    message: parts[4],
                    isHEAD: fullHash == currentHead
                ))
            }
        }
        return commits
    }

    func rollbackDeployCommand(path: String, targetCommit: String, stack: String, pm2Target: String?, githubToken: String? = nil) -> String {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let safeCommit = targetCommit.replacingOccurrences(of: "'", with: "'\\''")
        let st = stack.lowercased()
        let needsBuild = st == "react" || st == "next" || st == "static"
        let maybeBuild = st == "node" || st == "nestjs"
        let needsPm2 = st == "next" || st == "node" || st == "nestjs"
        let pm2 = (pm2Target ?? "").replacingOccurrences(of: "'", with: "'\\''")

        var script = """
        set +e
        cd '\(safe)' || exit 1
        \(Self.gitPrelude(token: githubToken))
        echo "== Rollback Deployment =="
        echo "path: $(pwd)"
        echo "rolling back to commit: \(safeCommit)"
        git reset --hard '\(safeCommit)'
        ST=$?
        if [ $ST -ne 0 ]; then
          echo "git reset failed (exit $ST)"
          exit $ST
        fi
        if [ -f package.json ]; then
          echo "== npm install =="
          run_live npm install --no-audit --no-fund
          ST=$?
          [ $ST -eq 0 ] || exit $ST
        fi
        """

        if needsBuild || maybeBuild {
            script.appendBash("""
            if grep -q '"build"' package.json 2>/dev/null; then
              echo "== npm run build =="
              run_live npm run build
              ST=$?
              [ $ST -eq 0 ] || exit $ST
            fi
            """)
        }

        if needsPm2 && !pm2.isEmpty {
            script.appendBash("""
            echo "== pm2 restart \(pm2) =="
            run_pm2 restart '\(pm2)' --update-env
            ST=$?
            [ $ST -eq 0 ] || exit $ST
            """)
        }

        script += "\necho ROLLBACK COMPLETE\n"
        return script
    }

    func fetchContainerCrashLogs(id: String, type: String) async -> ContainerCrashDiagnostic {
        let safe = id.replacingOccurrences(of: "'", with: "'\\''")
        var logs = ""
        var status = "unknown"
        var restarts = 0

        if type == "docker" {
            let logRes = await execAllowFail("docker logs --tail 100 '\(safe)' 2>&1", timeout: 15)
            logs = logRes.stdout + "\n" + logRes.stderr
            let inspRes = await execAllowFail("docker inspect --format '{{.State.Status}}|{{.RestartCount}}' '\(safe)' 2>/dev/null", timeout: 10)
            let parts = inspRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|")
            if parts.count >= 1 { status = String(parts[0]) }
            if parts.count >= 2 { restarts = Int(parts[1]) ?? 0 }
        } else {
            let logRes = await execAllowFail("pm2 logs '\(safe)' --err --lines 100 --nostream 2>&1", timeout: 15)
            logs = logRes.stdout + "\n" + logRes.stderr
            if logs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let allLogs = await execAllowFail("pm2 logs '\(safe)' --lines 100 --nostream 2>&1", timeout: 15)
                logs = allLogs.stdout + "\n" + allLogs.stderr
            }
            if let pm2List = try? await fetchPM2(), let proc = pm2List.first(where: { $0.name == id || String($0.id) == id }) {
                status = proc.status
                restarts = proc.restarts
            }
        }

        return BuildDiagnostics.analyzeContainerCrash(name: id, type: type, status: status, restarts: restarts, logs: logs)
    }

    func cloneProjectCommand(
        parent: String,
        folder: String,
        url: String,
        githubToken: String? = nil,
        envContent: String = "",
        runtime: String,
        projectId: String,
        pm2Name: String? = nil,
        pm2Start: String? = nil
    ) -> String {
        let parentSafe = parent.replacingOccurrences(of: "'", with: "'\\''")
        let folderSafe = folder.replacingOccurrences(of: "'", with: "'\\''")
        let urlSafe = url.replacingOccurrences(of: "'", with: "'\\''")
        let idSafe = projectId.replacingOccurrences(of: "'", with: "'\\''")
        let rt = runtime.lowercased() == "docker" ? "docker" : "pm2"
        let name = (pm2Name?.isEmpty == false ? pm2Name! : folder)
            .replacingOccurrences(of: "'", with: "'\\''")
        let startRaw = (pm2Start ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let startSafe = startRaw.range(of: #"[;&|`$<>\\]"#, options: .regularExpression) == nil
            ? startRaw.replacingOccurrences(of: "'", with: "'\\''")
            : ""
        let envB64 = Data(envContent.utf8).base64EncodedString()

        var script = """
        set +e
        PARENT='\(parentSafe)'
        FOLDER='\(folderSafe)'
        URL='\(urlSafe)'
        DEST="$PARENT/$FOLDER"
        \(Self.gitPrelude(token: githubToken))
        echo "== git clone =="
        echo "remote: $(sanitize_remote "$URL")"
        echo "dest: $DEST"
        if [ -z "$FOLDER" ] || [ "$FOLDER" = "." ] || [ "$FOLDER" = ".." ]; then
          echo "Invalid folder name"
          exit 1
        fi
        if [ -e "$DEST" ]; then
          echo "Destination already exists: $DEST"
          exit 1
        fi
        mkdir -p "$PARENT" || exit 1
        cd "$PARENT" || exit 1
        AUTH=$(auth_url "$URL")
        git -c safe.directory='*' clone -- "$AUTH" "$FOLDER" 2>&1 | redact_line
        ST=$?
        if [ $ST -ne 0 ]; then
          echo "git clone failed (exit $ST)"
          if [ -z "$GH_TOKEN" ]; then
            echo "If this is a private repo, add a GitHub token on the Token step."
          fi
          rm -rf "$DEST"
          exit $ST
        fi
        git -C "$DEST" -c safe.directory="$DEST" remote set-url origin "$(sanitize_remote "$URL")" >/dev/null 2>&1
        cd "$DEST" || exit 1
        echo "cloned: $(pwd)"
        """

        if !envContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            script.appendBash("""
            echo "== write .env =="
            echo \(envB64) | base64 -d > "$DEST/.env"
            echo "wrote $DEST/.env"
            """)
        }

        if rt == "docker" {
            script.appendBash("""
            echo "== runtime: docker =="
            DOCKER_NAME=$(printf '%s' "$FOLDER" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9._-')
            [ -z "$DOCKER_NAME" ] && DOCKER_NAME="app"
            if [ -f docker-compose.yml ] || [ -f docker-compose.yaml ] || [ -f compose.yml ] || [ -f compose.yaml ]; then
              echo "== docker compose up =="
              if command -v docker >/dev/null 2>&1; then
                run_live docker compose -p "$DOCKER_NAME" up -d --build 2>&1 || run_live docker-compose -p "$DOCKER_NAME" up -d --build 2>&1
                ST=$?
                [ $ST -eq 0 ] || exit $ST
              else
                echo "Docker is not installed or not in PATH"
                exit 1
              fi
            elif [ -f Dockerfile ]; then
              echo "== docker build =="
              run_live docker build -t "$DOCKER_NAME" .
              ST=$?
              [ $ST -eq 0 ] || exit $ST
              echo "== docker run =="
              ENVFILE=""
              [ -f .env ] && ENVFILE="--env-file .env"
              run_live docker run -d --name "$DOCKER_NAME" --restart unless-stopped $ENVFILE "$DOCKER_NAME"
              ST=$?
              [ $ST -eq 0 ] || exit $ST
            else
              echo "No docker-compose or Dockerfile found — repo cloned. Start a container from the Docker tab."
            fi
            """)
        } else {
            script.appendBash("""
            echo "== runtime: pm2 =="
            if [ -f package.json ]; then
              echo "== npm install =="
              run_live npm install --no-audit --no-fund
              ST=$?
              [ $ST -eq 0 ] || exit $ST
              if grep -q '"build"' package.json 2>/dev/null; then
                echo "== npm run build =="
                run_live npm run build
                ST=$?
                [ $ST -eq 0 ] || exit $ST
              fi
            fi
            """)
            if !startSafe.isEmpty {
                let parts = startRaw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                let launch: String
                if let first = parts.first, ["npm", "yarn", "pnpm", "node", "bun"].contains(first), parts.count > 1 {
                    let rest = parts.dropFirst().map { $0.replacingOccurrences(of: "'", with: "'\\''") }.joined(separator: " ")
                    launch = "run_pm2 start \(first) --name '\(name)' -- \(rest)"
                } else {
                    launch = "run_pm2 start '\(startSafe)' --name '\(name)'"
                }
                script.appendBash("""
                echo "== pm2 start \(startSafe) =="
                \(launch)
                ST=$?
                [ $ST -eq 0 ] || exit $ST
                """)
            } else {
                script.appendBash("""
                if [ -f ecosystem.config.js ] || [ -f ecosystem.config.cjs ] || [ -f ecosystem.config.mjs ]; then
                  ECO=$(ls ecosystem.config.js ecosystem.config.cjs ecosystem.config.mjs 2>/dev/null | head -n 1)
                  echo "== pm2 start $ECO =="
                  run_pm2 start "$ECO"
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                elif [ -f package.json ] && grep -q '"start"' package.json; then
                  echo "== pm2 start npm --name \(name) -- start =="
                  run_pm2 start npm --name '\(name)' -- start
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                elif [ -f dist/main.js ]; then
                  echo "== pm2 start dist/main.js =="
                  run_pm2 start dist/main.js --name '\(name)'
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                elif [ -f server.js ]; then
                  echo "== pm2 start server.js =="
                  run_pm2 start server.js --name '\(name)'
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                elif [ -f index.js ]; then
                  echo "== pm2 start index.js =="
                  run_pm2 start index.js --name '\(name)'
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                else
                  echo "Cloned. No start script found — assign PM2 from the project page."
                fi
                """)
            }
        }

        script.appendBash("""
        python3 - '\(idSafe)' '\(rt == "pm2" ? name : "")' '\(rt)' <<'PY'
        import json, os, sys, datetime
        pid, tgt, rt = sys.argv[1], sys.argv[2], sys.argv[3]
        os.makedirs("/var/www/serverLogs", exist_ok=True)
        p = "/var/www/serverLogs/projects.json"
        data = {}
        if os.path.isfile(p):
            try:
                with open(p, "r") as f:
                    data = json.load(f)
            except Exception:
                data = {}
        if not isinstance(data, dict):
            data = {}
        row = data.get(pid) or {}
        if tgt:
            row["pm2Target"] = tgt
        if rt:
            row["runtime"] = rt
        row["updatedAt"] = datetime.datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ")
        data[pid] = row
        with open(p, "w") as f:
            json.dump(data, f, indent=2)
        print("saved project meta")
        PY
        echo DONE
        """)
        return script
    }

    func createProjectCommand(plan: AddProjectPlan) -> String {
        let parentSafe = plan.parent.replacingOccurrences(of: "'", with: "'\\''")
        let folderSafe = plan.folder.replacingOccurrences(of: "'", with: "'\\''")
        let urlSafe = plan.url.replacingOccurrences(of: "'", with: "'\\''")
        let branchRaw = plan.branch.trimmingCharacters(in: .whitespacesAndNewlines)
        let branchSafe = branchRaw.replacingOccurrences(of: "'", with: "'\\''")
        let idSafe = plan.projectId.replacingOccurrences(of: "'", with: "'\\''")
        let rt = plan.runtime.rawValue // "pm2", "docker", "static"

        let pm2NameSafe = (plan.pm2Name.isEmpty ? plan.folder : plan.pm2Name)
            .replacingOccurrences(of: "'", with: "'\\''")
        let startRaw = plan.pm2Start.trimmingCharacters(in: .whitespacesAndNewlines)
        let startSafe = startRaw.range(of: #"[;&|`$<>\\]"#, options: .regularExpression) == nil
            ? startRaw.replacingOccurrences(of: "'", with: "'\\''")
            : ""

        let dockerRaw = plan.dockerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let dockerSafe = (dockerRaw.isEmpty ? plan.folder : dockerRaw)
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9._-]", with: "", options: .regularExpression)
        let dockerPortRaw = plan.dockerPortMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let dockerPortSafe = dockerPortRaw.range(of: #"^[0-9]{1,5}:[0-9]{1,5}(/(tcp|udp))?$"#, options: .regularExpression) != nil
            ? dockerPortRaw
            : ""

        let staticCmdRaw = plan.staticBuildCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        let staticCmdSafe = staticCmdRaw.range(of: #"[;&|`$<>\\]"#, options: .regularExpression) == nil
            ? staticCmdRaw
            : ""
        let staticOutRaw = plan.staticOutputDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let staticOutSafe = (staticOutRaw.isEmpty ? "auto" : staticOutRaw)
            .replacingOccurrences(of: "..", with: "")
            .replacingOccurrences(of: "'", with: "'\\''")

        let envB64 = Data(plan.envText.utf8).base64EncodedString()

        let domains = AddProjectWizard.parseDomains(plan.domain)
        let primaryDomain = domains.first ?? ""
        let siteFileName = primaryDomain.replacingOccurrences(of: "*", with: "_wildcard_")
        let proxyPortInt = Int(plan.proxyPort) ?? 3000
        let safePort = (1...65535).contains(proxyPortInt) ? String(proxyPortInt) : "3000"

        var script = """
        set +e
        PARENT='\(parentSafe)'
        FOLDER='\(folderSafe)'
        URL='\(urlSafe)'
        BRANCH='\(branchSafe)'
        DEST="$PARENT/$FOLDER"
        WEB_ROOT="$DEST"
        SUDO=""
        if [ "$(id -u)" -ne 0 ]; then
          SUDO="sudo -n"
        fi
        \(Self.gitPrelude(token: plan.token))
        install_node_deps() {
          if [ -f pnpm-lock.yaml ] && command -v pnpm >/dev/null 2>&1; then
            echo "== pnpm install =="
            run_live pnpm install --frozen-lockfile || run_live pnpm install
          elif [ -f yarn.lock ] && command -v yarn >/dev/null 2>&1; then
            echo "== yarn install =="
            run_live yarn install
          else
            echo "== npm install =="
            run_live npm install --no-audit --no-fund
          fi
        }
        run_node_build() {
          if [ -f pnpm-lock.yaml ] && command -v pnpm >/dev/null 2>&1; then
            echo "== pnpm build =="
            run_live pnpm build
          elif [ -f yarn.lock ] && command -v yarn >/dev/null 2>&1; then
            echo "== yarn build =="
            run_live yarn build
          else
            echo "== npm run build =="
            run_live npm run build
          fi
        }

        echo "== [1/5] git clone =="
        echo "remote: $(sanitize_remote "$URL")"
        echo "dest: $DEST"
        [ -n "$BRANCH" ] && echo "branch: $BRANCH"
        if [ -z "$FOLDER" ] || [ "$FOLDER" = "." ] || [ "$FOLDER" = ".." ]; then
          echo "Invalid folder name"
          exit 1
        fi
        if [ -e "$DEST" ]; then
          echo "Destination already exists: $DEST"
          exit 1
        fi
        mkdir -p "$PARENT" || exit 1
        cd "$PARENT" || exit 1
        AUTH=$(auth_url "$URL")
        if [ -n "$BRANCH" ]; then
          git -c safe.directory='*' clone --branch "$BRANCH" --single-branch -- "$AUTH" "$FOLDER" 2>&1 | redact_line
        else
          git -c safe.directory='*' clone -- "$AUTH" "$FOLDER" 2>&1 | redact_line
        fi
        ST=$?
        if [ $ST -ne 0 ]; then
          echo "git clone failed (exit $ST)"
          if [ -z "$GH_TOKEN" ]; then
            echo "If this is a private repo, add a GitHub token on the Source step."
          fi
          rm -rf "$DEST"
          exit $ST
        fi
        git -C "$DEST" -c safe.directory="$DEST" remote set-url origin "$(sanitize_remote "$URL")" >/dev/null 2>&1
        cd "$DEST" || exit 1
        echo "cloned: $(pwd)"
        """

        // Stage 2: .env
        if !plan.envText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            script.appendBash("""
            echo "== [2/5] write .env =="
            printf '%s' '\(envB64)' | base64 -d > "$DEST/.env"
            chmod 600 "$DEST/.env" 2>/dev/null || true
            echo "wrote $DEST/.env"
            """)
        } else if plan.copyEnvExampleIfEmpty {
            script.appendBash("""
            echo "== [2/5] environment =="
            if [ -f "$DEST/.env.example" ]; then
              cp "$DEST/.env.example" "$DEST/.env"
              echo "copied .env.example -> .env"
            elif [ -f "$DEST/.env.sample" ]; then
              cp "$DEST/.env.sample" "$DEST/.env"
              echo "copied .env.sample -> .env"
            else
              echo "no .env provided (skipped)"
            fi
            """)
        } else {
            script.appendBash("""
            echo "== [2/5] environment (skipped) =="
            """)
        }

        // Stage 3: Build & Runtime
        switch plan.runtime {
        case .docker:
            let finalDockerName = dockerSafe.isEmpty ? "app" : dockerSafe
            script.appendBash("""
            echo "== [3/5] runtime: docker (\(finalDockerName)) =="
            if ! command -v docker >/dev/null 2>&1; then
              echo "Docker is not installed or not in PATH"
              exit 1
            fi
            if [ -f docker-compose.yml ] || [ -f docker-compose.yaml ] || [ -f compose.yml ] || [ -f compose.yaml ]; then
              echo "== docker compose up =="
              run_live docker compose -p '\(finalDockerName)' up -d --build 2>&1 || run_live docker-compose -p '\(finalDockerName)' up -d --build 2>&1
              ST=$?
              [ $ST -eq 0 ] || exit $ST
            elif [ -f Dockerfile ]; then
              echo "== docker build =="
              run_live docker build -t '\(finalDockerName)' .
              ST=$?
              [ $ST -eq 0 ] || exit $ST
              echo "== docker run =="
              ENVFILE=""
              [ -f .env ] && ENVFILE="--env-file .env"
              PORTFLAG=""
              \(dockerPortSafe.isEmpty ? "" : "PORTFLAG=\"-p \(dockerPortSafe)\"")
              docker rm -f '\(finalDockerName)' >/dev/null 2>&1 || true
              run_live docker run -d --name '\(finalDockerName)' --restart unless-stopped $PORTFLAG $ENVFILE '\(finalDockerName)'
              ST=$?
              [ $ST -eq 0 ] || exit $ST
            else
              echo "No docker-compose or Dockerfile found — repo cloned. Start a container from the Docker tab."
            fi
            """)

        case .pm2:
            script.appendBash("""
            echo "== [3/5] runtime: pm2 (\(pm2NameSafe)) =="
            if [ -f package.json ]; then
              install_node_deps
              ST=$?
              [ $ST -eq 0 ] || exit $ST
            """)
            if plan.pm2RunBuild {
                script.appendBash("""
                  if grep -q '"build"' package.json 2>/dev/null; then
                    run_node_build
                    ST=$?
                    [ $ST -eq 0 ] || exit $ST
                  fi
                """)
            }
            script.appendBash("""
            fi
            """)
            if !startSafe.isEmpty {
                let parts = startRaw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                let launch: String
                if let first = parts.first, ["npm", "yarn", "pnpm", "node", "bun"].contains(first), parts.count > 1 {
                    let rest = parts.dropFirst().map { $0.replacingOccurrences(of: "'", with: "'\\''") }.joined(separator: " ")
                    launch = "run_pm2 start \(first) --name '\(pm2NameSafe)' -- \(rest)"
                } else {
                    launch = "run_pm2 start '\(startSafe)' --name '\(pm2NameSafe)'"
                }
                script.appendBash("""
                echo "== pm2 start \(startSafe) =="
                \(launch)
                ST=$?
                [ $ST -eq 0 ] || exit $ST
                run_pm2 save >/dev/null 2>&1 || true
                """)
            } else {
                script.appendBash("""
                if [ -f ecosystem.config.js ] || [ -f ecosystem.config.cjs ] || [ -f ecosystem.config.mjs ]; then
                  ECO=$(ls ecosystem.config.js ecosystem.config.cjs ecosystem.config.mjs 2>/dev/null | head -n 1)
                  echo "== pm2 start $ECO =="
                  run_pm2 start "$ECO"
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                  run_pm2 save >/dev/null 2>&1 || true
                elif [ -f package.json ] && grep -q '"start"' package.json; then
                  echo "== pm2 start npm --name \(pm2NameSafe) -- start =="
                  run_pm2 start npm --name '\(pm2NameSafe)' -- start
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                  run_pm2 save >/dev/null 2>&1 || true
                elif [ -f dist/main.js ]; then
                  echo "== pm2 start dist/main.js =="
                  run_pm2 start dist/main.js --name '\(pm2NameSafe)'
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                  run_pm2 save >/dev/null 2>&1 || true
                elif [ -f server.js ]; then
                  echo "== pm2 start server.js =="
                  run_pm2 start server.js --name '\(pm2NameSafe)'
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                  run_pm2 save >/dev/null 2>&1 || true
                elif [ -f index.js ]; then
                  echo "== pm2 start index.js =="
                  run_pm2 start index.js --name '\(pm2NameSafe)'
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                  run_pm2 save >/dev/null 2>&1 || true
                else
                  echo "Cloned. No start script found — assign PM2 from the project page."
                fi
                """)
            }

        case .staticBuild:
            script.appendBash("""
            echo "== [3/5] runtime: static build =="
            if [ -f package.json ]; then
              install_node_deps
              ST=$?
              [ $ST -eq 0 ] || exit $ST
            """)
            if !staticCmdSafe.isEmpty {
                script.appendBash("""
                  echo "== build: \(staticCmdSafe) =="
                  run_live \(staticCmdSafe)
                  ST=$?
                  [ $ST -eq 0 ] || exit $ST
                """)
            } else {
                script.appendBash("""
                  if grep -q '"build"' package.json 2>/dev/null; then
                    run_node_build
                    ST=$?
                    [ $ST -eq 0 ] || exit $ST
                  else
                    echo "No build script in package.json — serving repository files directly."
                  fi
                """)
            }
            script.appendBash("""
            else
              echo "No package.json found — serving static files directly."
            fi
            STATIC_OUT='\(staticOutSafe)'
            if [ "$STATIC_OUT" = "auto" ]; then
              if [ -d "$DEST/dist" ]; then WEB_ROOT="$DEST/dist"
              elif [ -d "$DEST/build" ]; then WEB_ROOT="$DEST/build"
              elif [ -d "$DEST/out" ]; then WEB_ROOT="$DEST/out"
              elif [ -d "$DEST/public" ]; then WEB_ROOT="$DEST/public"
              else WEB_ROOT="$DEST"
              fi
            elif [ "$STATIC_OUT" = "." ]; then
              WEB_ROOT="$DEST"
            else
              WEB_ROOT="$DEST/$STATIC_OUT"
            fi
            if [ ! -d "$WEB_ROOT" ]; then
              echo "Static output directory does not exist: $WEB_ROOT"
              exit 1
            fi
            echo "static web root: $WEB_ROOT"
            """)
        }

        // Stage 4: Nginx & SSL
        if plan.configureNginx, !domains.isEmpty {
            let safeSite = siteFileName.replacingOccurrences(of: "'", with: "'\\''")
            let certPathVar: String?
            let keyPathVar: String?

            switch plan.sslMode {
            case .none, .letsEncrypt:
                certPathVar = nil
                keyPathVar = nil
            case .attachExisting:
                certPathVar = "__CERT_PATH__"
                keyPathVar = "__KEY_PATH__"
            case .customPaste:
                certPathVar = "/etc/nginx/ssl/\(siteFileName)/fullchain.pem"
                keyPathVar = "/etc/nginx/ssl/\(siteFileName)/privkey.pem"
            }

            let nginxTemplate = Self.buildProjectNginxConfig(
                plan: plan,
                domains: domains,
                proxyPort: safePort,
                certPath: certPathVar,
                keyPath: keyPathVar
            )
            let nginxB64 = Data(nginxTemplate.utf8).base64EncodedString()

            script.appendBash("""
            echo "== [4/5] nginx configuration (\(siteFileName)) =="
            if ! command -v nginx >/dev/null 2>&1; then
              echo "Nginx not found — attempting install..."
              if command -v apt-get >/dev/null 2>&1; then
                $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y nginx
                ST=$?
                [ $ST -eq 0 ] || { echo "Failed to install nginx (sudo/root required)"; exit $ST; }
                $SUDO systemctl enable nginx >/dev/null 2>&1 || true
                $SUDO systemctl start nginx >/dev/null 2>&1 || true
              else
                echo "Nginx is not installed and apt-get is unavailable. Install nginx first."
                exit 1
              fi
            fi
            """)

            if plan.sslMode == .customPaste {
                let certB64 = Data(plan.customCertPEM.utf8).base64EncodedString()
                let keyB64 = Data(plan.customKeyPEM.utf8).base64EncodedString()
                script.appendBash("""
                echo "== write custom SSL certificate =="
                SSL_DIR="/etc/nginx/ssl/'\(safeSite)'"
                mkdir -p "$SSL_DIR" 2>/dev/null || $SUDO mkdir -p "$SSL_DIR" || exit 1
                TMP_CERT="/tmp/sctl_cert_$$.pem"
                TMP_KEY="/tmp/sctl_key_$$.pem"
                printf '%s' '\(certB64)' | base64 -d > "$TMP_CERT"
                printf '%s' '\(keyB64)' | base64 -d > "$TMP_KEY"
                mv "$TMP_CERT" "$SSL_DIR/fullchain.pem" 2>/dev/null || $SUDO mv "$TMP_CERT" "$SSL_DIR/fullchain.pem" || exit 1
                mv "$TMP_KEY" "$SSL_DIR/privkey.pem" 2>/dev/null || $SUDO mv "$TMP_KEY" "$SSL_DIR/privkey.pem" || exit 1
                chmod 644 "$SSL_DIR/fullchain.pem" 2>/dev/null || $SUDO chmod 644 "$SSL_DIR/fullchain.pem" || true
                chmod 600 "$SSL_DIR/privkey.pem" 2>/dev/null || $SUDO chmod 600 "$SSL_DIR/privkey.pem" || true
                echo "wrote SSL files in $SSL_DIR"
                """)
            } else if plan.sslMode == .attachExisting {
                let safeCert = plan.existingCertPath.replacingOccurrences(of: "'", with: "'\\''")
                let safeKey = plan.existingKeyPath.replacingOccurrences(of: "'", with: "'\\''")
                script.appendBash("""
                CERT_PATH='\(safeCert)'
                KEY_PATH='\(safeKey)'
                if [ ! -f "$CERT_PATH" ] && ! $SUDO test -f "$CERT_PATH" 2>/dev/null; then
                  echo "Existing SSL certificate not found: $CERT_PATH"
                  exit 1
                fi
                if [ ! -f "$KEY_PATH" ] && ! $SUDO test -f "$KEY_PATH" 2>/dev/null; then
                  echo "Existing SSL private key not found: $KEY_PATH"
                  exit 1
                fi
                echo "attaching existing SSL cert: $CERT_PATH"
                """)
            }

            script.appendBash("""
            SITE_NAME='\(safeSite)'
            if [ -d /etc/nginx/sites-available ]; then
              NGINX_DEST="/etc/nginx/sites-available/$SITE_NAME"
              NGINX_LINK="/etc/nginx/sites-enabled/$SITE_NAME"
            elif [ -d /etc/nginx/conf.d ]; then
              NGINX_DEST="/etc/nginx/conf.d/${SITE_NAME}.conf"
              NGINX_LINK=""
            else
              NGINX_DEST="/etc/nginx/$SITE_NAME"
              NGINX_LINK=""
            fi
            NGINX_TMP="/tmp/sctl_nginx_create_$$.conf"
            NGINX_BAK="/tmp/sctl_nginx_create_bak_$$.conf"
            if [ -f "$NGINX_DEST" ]; then
              cp -a "$NGINX_DEST" "$NGINX_BAK" 2>/dev/null || $SUDO cp -a "$NGINX_DEST" "$NGINX_BAK" 2>/dev/null || true
            fi
            python3 - '\(nginxB64)' "$WEB_ROOT" "${CERT_PATH:-}" "${KEY_PATH:-}" "$NGINX_TMP" <<'PY'
            import base64, sys
            raw = base64.b64decode(sys.argv[1]).decode("utf-8")
            raw = raw.replace("__WEB_ROOT__", sys.argv[2])
            if sys.argv[3]:
                raw = raw.replace("__CERT_PATH__", sys.argv[3])
            if sys.argv[4]:
                raw = raw.replace("__KEY_PATH__", sys.argv[4])
            with open(sys.argv[5], "w") as f:
                f.write(raw)
            PY
            cp "$NGINX_TMP" "$NGINX_DEST" 2>/dev/null || $SUDO cp "$NGINX_TMP" "$NGINX_DEST" || { rm -f "$NGINX_TMP"; echo "Permission denied writing $NGINX_DEST"; exit 1; }
            rm -f "$NGINX_TMP"
            if [ -n "$NGINX_LINK" ]; then
              ln -sf "$NGINX_DEST" "$NGINX_LINK" 2>/dev/null || $SUDO ln -sf "$NGINX_DEST" "$NGINX_LINK" || { echo "Failed to enable $NGINX_LINK"; exit 1; }
            fi
            TEST_OUT=$(nginx -t 2>&1 || $SUDO nginx -t 2>&1)
            TEST_ST=$?
            if [ $TEST_ST -ne 0 ]; then
              if [ -f "$NGINX_BAK" ]; then
                cp "$NGINX_BAK" "$NGINX_DEST" 2>/dev/null || $SUDO cp "$NGINX_BAK" "$NGINX_DEST" 2>/dev/null || true
                rm -f "$NGINX_BAK"
              fi
              echo "Nginx config test failed:"
              echo "$TEST_OUT"
              exit $TEST_ST
            fi
            rm -f "$NGINX_BAK" 2>/dev/null || true
            ($SUDO systemctl reload nginx 2>&1 || nginx -s reload 2>&1 || $SUDO nginx -s reload 2>&1) || { echo "Nginx reload failed"; exit 1; }
            echo "nginx site active: $NGINX_DEST"
            """)

            if plan.sslMode == .letsEncrypt {
                let dFlags = domains.map { "-d '\($0.replacingOccurrences(of: "'", with: "'\\''"))'" }.joined(separator: " ")
                let safeMail = plan.sslEmail.replacingOccurrences(of: "'", with: "'\\''")
                let mailFlag = safeMail.isEmpty ? "--register-unsafely-without-email" : "-m '\(safeMail)'"
                let redirFlag = plan.sslRedirectHTTPS ? "--redirect" : "--no-redirect"
                script.appendBash("""
                echo "== [5/5] Free SSL (Certbot) =="
                if ! command -v certbot >/dev/null 2>&1; then
                  \(plan.autoInstallCertbot ? """
                  echo "Certbot not found — attempting install..."
                  if command -v apt-get >/dev/null 2>&1; then
                    $SUDO apt-get update && $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y certbot python3-certbot-nginx
                    ST=$?
                    if [ $ST -ne 0 ]; then
                      echo "Failed to install certbot. Project & HTTP Nginx site are live; install certbot and retry SSL."
                      exit $ST
                    fi
                  else
                    echo "Certbot is not installed and apt-get is unavailable. Project & HTTP Nginx site are live."
                    exit 1
                  fi
                  """ : """
                  echo "Certbot is not installed. Project & HTTP Nginx site are live; install certbot from Server Setup and issue SSL from Nginx tab."
                  exit 1
                  """)
                fi
                run_live $SUDO certbot --nginx \(dFlags) \(mailFlag) \(redirFlag) --non-interactive --agree-tos 2>&1
                ST=$?
                if [ $ST -ne 0 ]; then
                  echo "Certbot failed (exit $ST). NOTE: Your project and HTTP Nginx config are live — verify DNS points to this server and retry SSL from the Nginx tab."
                  exit $ST
                fi
                echo "Free SSL certificate issued & attached!"
                """)
            } else {
                script.appendBash("""
                echo "== [5/5] SSL complete (\(plan.sslMode.label)) =="
                """)
            }
        } else {
            script.appendBash("""
            echo "== [4/5] nginx & SSL (skipped) =="
            """)
        }

        // Stage 6: Persist metadata
        let pm2Meta = rt == "pm2" ? pm2NameSafe : ""
        let dockerMeta = rt == "docker" ? (dockerSafe.isEmpty ? "app" : dockerSafe) : ""
        let domainMeta = plan.configureNginx ? domains.joined(separator: " ").replacingOccurrences(of: "'", with: "'\\''") : ""
        let nginxSiteMeta = plan.configureNginx ? siteFileName.replacingOccurrences(of: "'", with: "'\\''") : ""
        let sslMeta = plan.configureNginx ? plan.sslMode.rawValue : "none"

        script.appendBash("""
        python3 - '\(idSafe)' '\(pm2Meta)' '\(rt)' '\(dockerMeta)' '\(domainMeta)' '\(nginxSiteMeta)' '\(safePort)' "$WEB_ROOT" '\(sslMeta)' "$DEST" <<'PY'
        import json, os, sys, datetime
        pid, pm2_tgt, rt, docker_name, domain, nginx_site, port, web_root, ssl_mode, dest = sys.argv[1:11]
        os.makedirs("/var/www/serverLogs", exist_ok=True)
        p = "/var/www/serverLogs/projects.json"
        data = {}
        if os.path.isfile(p):
            try:
                with open(p, "r") as f:
                    data = json.load(f)
            except Exception:
                data = {}
        if not isinstance(data, dict):
            data = {}
        now_iso = datetime.datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ")
        row = data.get(pid) or {}
        if pm2_tgt:
            row["pm2Target"] = pm2_tgt
        if rt:
            row["runtime"] = rt
        if docker_name:
            row["dockerName"] = docker_name
        if domain:
            row["domain"] = domain
        if nginx_site:
            row["nginxSite"] = nginx_site
        if port:
            row["port"] = port
        if web_root:
            row["webRoot"] = web_root
        if ssl_mode:
            row["sslMode"] = ssl_mode
        row["updatedAt"] = now_iso
        data[pid] = row
        with open(p, "w") as f:
            json.dump(data, f, indent=2)

        if os.path.isdir(dest):
            local_p = os.path.join(dest, ".stt-project.json")
            lrow = {}
            if os.path.isfile(local_p):
                try:
                    with open(local_p, "r") as f:
                        lrow = json.load(f) or {}
                except Exception:
                    lrow = {}
            lrow.update(row)
            with open(local_p, "w") as f:
                json.dump(lrow, f, indent=2)
        print("saved project meta")
        PY
        echo DONE
        """)
        return script
    }

    private static func buildProjectNginxConfig(
        plan: AddProjectPlan,
        domains: [String],
        proxyPort: String,
        certPath: String?,
        keyPath: String?
    ) -> String {
        let serverNames = domains.joined(separator: " ")

        let locationBlock: String
        if plan.runtime == .staticBuild {
            let tryTarget = plan.isSPA ? "/index.html" : "=404"
            locationBlock = """
                root __WEB_ROOT__;
                index index.html index.htm;

                location / {
                    try_files $uri $uri/ \(tryTarget);
                }
            """
        } else {
            let wsHeaders = plan.enableWebSockets ? """
                    proxy_http_version 1.1;
                    proxy_set_header Upgrade $http_upgrade;
                    proxy_set_header Connection 'upgrade';
                    proxy_cache_bypass $http_upgrade;
            """ : """
                    proxy_http_version 1.1;
            """
            locationBlock = """
                client_max_body_size 50M;

                location / {
                    proxy_pass http://127.0.0.1:\(proxyPort);
            \(wsHeaders)
                    proxy_set_header Host $host;
                    proxy_set_header X-Real-IP $remote_addr;
                    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                    proxy_set_header X-Forwarded-Proto $scheme;
                }
            """
        }

        if let certPath, let keyPath {
            if plan.sslRedirectHTTPS {
                return """
                server {
                    listen 80;
                    server_name \(serverNames);
                    return 301 https://$host$request_uri;
                }

                server {
                    listen 443 ssl http2;
                    server_name \(serverNames);

                    ssl_certificate \(certPath);
                    ssl_certificate_key \(keyPath);
                    ssl_protocols TLSv1.2 TLSv1.3;
                    ssl_ciphers HIGH:!aNULL:!MD5;

                \(locationBlock)
                }
                """
            } else {
                return """
                server {
                    listen 80;
                    listen 443 ssl http2;
                    server_name \(serverNames);

                    ssl_certificate \(certPath);
                    ssl_certificate_key \(keyPath);
                    ssl_protocols TLSv1.2 TLSv1.3;
                    ssl_ciphers HIGH:!aNULL:!MD5;

                \(locationBlock)
                }
                """
            }
        }

        return """
        server {
            listen 80;
            server_name \(serverNames);

        \(locationBlock)
        }
        """
    }

    func gitPull(path: String, githubToken: String? = nil) async throws -> String {
        let result = await execAllowFail(gitPullCommand(path: path, githubToken: githubToken), timeout: 90)
        let msg = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(msg.isEmpty ? "git pull failed" : msg) }
        return msg
    }

    func gitPush(path: String, githubToken: String? = nil) async throws -> String {
        let result = await execAllowFail(gitPushCommand(path: path, githubToken: githubToken), timeout: 90)
        let msg = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(msg.isEmpty ? "git push failed" : msg) }
        return msg
    }

    func deploy(path: String, stack: String, pm2Target: String?, githubToken: String? = nil) async throws -> String {
        let result = await execAllowFail(deployCommand(path: path, stack: stack, pm2Target: pm2Target, githubToken: githubToken), timeout: 240)
        let msg = [result.stdout, result.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0 { throw RemoteError.failed(msg.isEmpty ? "Deploy failed" : msg) }
        return msg
    }

    /// GitHub PAT as a one-shot pull/push URL (same as the web dashboard). Never written into origin.
    static func gitPrelude(token: String?) -> String {
        let tokenSafe = (token ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "'", with: "'\\''")
        return """
        set -o pipefail
        export GIT_TERMINAL_PROMPT=0
        export GIT_ASKPASS=echo
        export GIT_FLUSH=1
        export PYTHONUNBUFFERED=1
        export npm_config_progress=false
        export GH_TOKEN='\(tokenSafe)'
        if [ -n "$GH_TOKEN" ]; then
          export GITHUB_TOKEN="$GH_TOKEN"
          export NODE_AUTH_TOKEN="$GH_TOKEN"
        fi
        export PATH="/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"
        [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
        redact_line() {
          python3 -u -c 'import os,sys; tok=os.environ.get("GH_TOKEN") or ""; exec("for line in sys.stdin:\\n    sys.stdout.write(line.replace(tok, chr(42)*3) if tok else line)\\n    sys.stdout.flush()")'
        }
        sanitize_remote() {
          python3 -c 'import re,sys; s=sys.argv[1]; s=re.sub(r"https://[^/@]+@","https://",s); print(s)' "$1"
        }
        auth_url() {
          python3 -c 'import os,re,sys; from urllib.parse import urlparse; url=sys.argv[1]; tok=os.environ.get("GH_TOKEN") or ""; https=url.strip(); m=re.match(r"^git@([^:]+):(.+)$", https); https=("https://%s/%s"%(m.group(1), m.group(2).lstrip("/"))) if m else https; p=urlparse(https); host=p.hostname or ""; path=p.path or ""; print(("https://x-access-token:%s@%s%s"%(tok, host, path)) if (tok and host) else url)' "$1"
        }
        run_live() {
          if command -v stdbuf >/dev/null 2>&1; then
            stdbuf -oL -eL "$@"
          else
            "$@"
          fi
        }
        gitx() {
          run_live git -c safe.directory="$(pwd)" -c safe.directory='*' "$@"
        }
        pkg_fingerprint() {
          python3 -c 'import hashlib,os; h=hashlib.sha256(); [h.update(open(f,"rb").read() if os.path.isfile(f) else b"-") for f in ("package.json","package-lock.json","yarn.lock","pnpm-lock.yaml")]; print(h.hexdigest())'
        }
        run_pm2() {
          command -v pm2 >/dev/null 2>&1 && pm2 "$@" && return 0
          return 1
        }
        do_git_pull() {
          if ! gitx rev-parse --is-inside-work-tree >/dev/null 2>&1; then
            echo "Not a git repository"
            return 1
          fi
          BRANCH=$(gitx rev-parse --abbrev-ref HEAD)
          ORIGIN=$(gitx remote get-url origin 2>/dev/null || true)
          echo "branch: $BRANCH"
          if [ -n "$ORIGIN" ]; then
            echo "remote: $(sanitize_remote "$ORIGIN")"
          fi
          PULL_OUT=""
          if [ -z "$ORIGIN" ]; then
            PULL_OUT=$(gitx pull --ff-only 2>&1)
            ST=$?
          elif [ -n "$GH_TOKEN" ]; then
            AUTH=$(auth_url "$ORIGIN")
            PULL_OUT=$(gitx pull --ff-only "$AUTH" "$BRANCH" 2>&1)
            ST=$?
          else
            PULL_OUT=$(gitx pull --ff-only origin "$BRANCH" 2>&1 || gitx pull --ff-only 2>&1)
            ST=$?
          fi
          echo "$PULL_OUT" | redact_line
          if [ $ST -ne 0 ]; then
            if echo "$PULL_OUT" | grep -qiE "conflict|unmerged|merge failed|Not possible to fast-forward"; then
              echo "MERGE_CONFLICT_DETECTED=1"
              echo "Merge conflicts detected during pull."
              return 79
            fi
          fi
          return $ST
        }
        do_git_push() {
          if ! gitx rev-parse --is-inside-work-tree >/dev/null 2>&1; then
            echo "Not a git repository"
            return 1
          fi
          BRANCH=$(gitx rev-parse --abbrev-ref HEAD)
          ORIGIN=$(gitx remote get-url origin 2>/dev/null || true)
          echo "branch: $BRANCH"
          if [ -n "$ORIGIN" ]; then
            echo "remote: $(sanitize_remote "$ORIGIN")"
          fi
          if [ -z "$ORIGIN" ]; then
            echo "No remote.origin.url"
            return 1
          fi
          if [ -n "$GH_TOKEN" ]; then
            AUTH=$(auth_url "$ORIGIN")
            gitx push "$AUTH" "HEAD:refs/heads/$BRANCH" 2>&1 | redact_line
            return $?
          fi
          gitx push origin "HEAD:refs/heads/$BRANCH" 2>&1 | redact_line
        }
        """
    }

    private static func parseHealth(_ text: String) -> ServerHealth {
        var map: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { map[String(parts[0])] = String(parts[1]).trimmingCharacters(in: .whitespaces) }
        }
        let load = (map["LOAD"] ?? "0 0 0").split(separator: " ").compactMap { Double($0) }
        let rawPorts = map["PORTS"] ?? ""
        let portsList = rawPorts.isEmpty ? [] : rawPorts.split(separator: ",").map(String.init)

        let ramTotKb = Int64(map["RAM_TOT_KB"] ?? "0") ?? 0
        let ramAvailKb = Int64(map["RAM_AVAIL_KB"] ?? "0") ?? 0
        let ramFreeKb = Int64(map["RAM_FREE_KB"] ?? "0") ?? 0
        let ramBufCacheKb = Int64(map["RAM_BUF_CACHE_KB"] ?? "0") ?? 0
        let ramUsedKb = max(0, ramTotKb - ramAvailKb)

        let swapTotKb = Int64(map["SWAP_TOT_KB"] ?? "0") ?? 0
        let swapUsedKb = Int64(map["SWAP_USED_KB"] ?? "0") ?? 0
        let swapFreeKb = Int64(map["SWAP_FREE_KB"] ?? "0") ?? 0
        let swapPct = Double(map["SWAP_PCT"] ?? "0") ?? 0

        let cores = Int(map["CORES"] ?? "1") ?? 1
        let cpuModel = map["CPU_MODEL"] ?? "—"
        let cpuMhz = map["CPU_MHZ"] ?? "—"
        let iowait = Double(map["IOWAIT"] ?? "0") ?? 0
        let steal = Double(map["STEAL"] ?? "0") ?? 0

        let serverType = map["SERVER_TYPE"] ?? ""
        let serverVendor = map["SERVER_VENDOR"] ?? ""
        let virt = map["VIRT"] ?? ""
        let cloud = map["CLOUD"] ?? "Custom / Dedicated"

        let overview = SystemOverview(
            osName: map["OS"] ?? "—",
            kernel: map["KERNEL"] ?? "—",
            arch: map["ARCH"] ?? "—",
            publicIP: map["IP"] ?? "—",
            listeningPorts: portsList,
            nginxRunning: map["NGINX"] == "1",
            mongoRunning: map["MONGO"] == "1",
            dockerRunning: map["DOCKER"] == "1",
            pm2Running: map["PM2"] == "1",
            ufwActive: map["UFW"] == "1",
            redisRunning: map["REDIS"] == "1",
            cpuCores: cores,
            cpuModel: cpuModel,
            cpuMhz: cpuMhz,
            serverType: serverType.isEmpty ? (serverVendor.isEmpty ? "Linux Host" : serverVendor) : serverType,
            serverVendor: serverVendor.isEmpty ? "—" : serverVendor,
            virtualization: virt.isEmpty ? "—" : virt.uppercased(),
            cloudProvider: cloud
        )

        return ServerHealth(
            cpu: Double(map["CPU"] ?? "0") ?? 0,
            ram: Double(map["RAM"] ?? "0") ?? 0,
            disk: Double(map["DISK"] ?? "0") ?? 0,
            uptime: map["UPTIME"] ?? "—",
            load: [load.first ?? 0, load.dropFirst().first ?? 0, load.dropFirst(2).first ?? 0],
            connections: Int(map["CONN"] ?? "0") ?? 0,
            hostname: map["HOST"] ?? "",
            overview: overview,
            ramTotalBytes: ramTotKb * 1024,
            ramUsedBytes: ramUsedKb * 1024,
            ramAvailableBytes: ramAvailKb * 1024,
            ramFreeBytes: ramFreeKb * 1024,
            ramBuffersCachedBytes: ramBufCacheKb * 1024,
            swapTotalBytes: swapTotKb * 1024,
            swapUsedBytes: swapUsedKb * 1024,
            swapFreeBytes: swapFreeKb * 1024,
            swapPercent: swapPct,
            iowait: iowait,
            cpuSteal: steal
        )
    }

    static func parseListeningPortsByPid(_ text: String) -> [Int: [Int]] {
        var pidToPorts: [Int: [Int]] = [:]
        let lines = text.split(separator: "\n")
        for line in lines {
            let str = String(line)
            if str.contains("pid=") {
                let pidParts = str.components(separatedBy: "pid=")
                for part in pidParts.dropFirst() {
                    let digits = part.prefix(while: { $0.isNumber })
                    if let pid = Int(digits), pid > 0 {
                        let cols = str.split(whereSeparator: { $0.isWhitespace })
                        for col in cols {
                            if let colonIdx = col.lastIndex(of: ":") {
                                let portStr = col[col.index(after: colonIdx)...]
                                if let port = Int(portStr), port > 0 && port < 65536 {
                                    if !pidToPorts[pid, default: []].contains(port) {
                                        pidToPorts[pid, default: []].append(port)
                                    }
                                }
                            }
                        }
                    }
                }
            } else if str.contains("LISTEN") || str.contains("tcp") || str.contains("udp") {
                let cols = str.split(whereSeparator: { $0.isWhitespace })
                for col in cols {
                    if col.contains("/") {
                        let parts = col.split(separator: "/")
                        if let first = parts.first, let pid = Int(first), pid > 0 {
                            for addr in cols {
                                if let colonIdx = addr.lastIndex(of: ":") {
                                    let portStr = addr[addr.index(after: colonIdx)...]
                                    if let port = Int(portStr), port > 0 && port < 65536 {
                                        if !pidToPorts[pid, default: []].contains(port) {
                                            pidToPorts[pid, default: []].append(port)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if cols.count >= 2, let pid = Int(cols[1]), pid > 0 {
                    for addr in cols {
                        if let colonIdx = addr.lastIndex(of: ":") {
                            let portStr = addr[addr.index(after: colonIdx)...]
                            if let port = Int(portStr), port > 0 && port < 65536 {
                                if !pidToPorts[pid, default: []].contains(port) {
                                    pidToPorts[pid, default: []].append(port)
                                }
                            }
                        }
                    }
                }
            }
        }
        return pidToPorts
    }

    private static func parsePM2(
        _ text: String,
        pidToPorts: [Int: [Int]] = [:],
        nameToBranch: [String: String] = [:],
        pmIdToPort: [Int: String] = [:],
        nameToPort: [String: String] = [:],
        pmIdToStorage: [Int: (dir: Int64, log: Int64)] = [:],
        nameToStorage: [String: (dir: Int64, log: Int64)] = [:]
    ) -> [PM2Process] {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = raw.firstIndex(of: "["),
              let data = String(raw[start...]).data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        let now = Date().timeIntervalSince1970 * 1000
        return arr.map { proc in
            let env = proc["pm2_env"] as? [String: Any] ?? [:]
            let monit = proc["monit"] as? [String: Any] ?? [:]
            let started = (env["pm_uptime"] as? Double) ?? Double(env["pm_uptime"] as? Int ?? 0)
            let mem = (monit["memory"] as? Double) ?? Double(monit["memory"] as? Int ?? 0)
            let status = String(describing: env["status"] ?? "stopped").lowercased()
            let mapped = (status == "online" || status == "launching") ? "online" : (status == "errored" || status == "error") ? "errored" : "stopped"
            let execModeRaw = String(describing: env["exec_mode"] ?? "fork_mode").replacingOccurrences(of: "_mode", with: "")
            let instancesVal = (env["instances"] as? Int) ?? Int(String(describing: env["instances"] ?? "1")) ?? 1
            let maxMem = String(describing: env["max_memory_restart"] ?? "")
            let pid = (proc["pid"] as? Int) ?? 0
            let name = String(describing: proc["name"] ?? env["name"] ?? "unknown")
            let pmId = (proc["pm_id"] as? Int) ?? (env["pm_id"] as? Int) ?? 0

            var detectedPort = ""
            if let p = pmIdToPort[pmId], !p.isEmpty {
                detectedPort = p
            } else if let p = nameToPort[name], !p.isEmpty {
                detectedPort = p
            } else if pid > 0, let ports = pidToPorts[pid], !ports.isEmpty {
                detectedPort = ports.sorted().map(String.init).joined(separator: ", ")
            }

            if detectedPort.isEmpty {
                if let p = env["PORT"] ?? (env["env"] as? [String: Any])?["PORT"] ?? env["port"] ?? (env["env"] as? [String: Any])?["NEXT_PUBLIC_PORT"] {
                    let s = String(describing: p).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty && s != "<null>" && s != "0" {
                        detectedPort = s
                    }
                }
            }

            if detectedPort.isEmpty {
                if let args = env["args"] as? [String] {
                    for (i, a) in args.enumerated() {
                        if (a == "-p" || a == "--port") && i + 1 < args.count {
                            detectedPort = args[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                            break
                        } else if a.hasPrefix("-p=") || a.hasPrefix("--port=") {
                            detectedPort = String(a.split(separator: "=").last ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            break
                        }
                    }
                } else if let argsStr = env["args"] as? String {
                    if let match = argsStr.range(of: #"(?:-p|--port)[=\s]+(\d+)"#, options: .regularExpression) {
                        let sub = argsStr[match]
                        let digits = sub.split(whereSeparator: { !$0.isNumber }).last.map(String.init) ?? ""
                        if !digits.isEmpty { detectedPort = digits }
                    }
                }
            }

            let branch = nameToBranch[name] ?? ""
            let storage = pmIdToStorage[pmId] ?? nameToStorage[name] ?? (0, 0)

            return PM2Process(
                id: pmId,
                name: name,
                status: mapped,
                cpu: (monit["cpu"] as? Double) ?? Double(monit["cpu"] as? Int ?? 0),
                memory: Int((mem / (1024 * 1024)).rounded()),
                uptime: started > 0 ? max(0, now - started) : 0,
                restarts: (env["restart_time"] as? Int) ?? 0,
                pid: pid,
                cwd: String(describing: env["pm_cwd"] ?? ""),
                execMode: execModeRaw,
                instances: instancesVal,
                maxMemoryRestart: maxMem,
                startedAtMs: started,
                port: detectedPort,
                branch: branch,
                storageBytes: storage.dir + storage.log,
                logBytes: storage.log
            )
        }
    }

    private static func parseDocker(_ text: String, stats: [String: (Double, Int)]) -> [DockerContainer] {
        var rows: [DockerContainer] = []
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
                  let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let fullId = String(describing: row["ID"] ?? row["Id"] ?? "")
            let id = String(fullId.prefix(12))
            let name = String(describing: row["Names"] ?? row["Name"] ?? "")
                .split(separator: ",").first.map(String.init)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
            let stateRaw = String(describing: row["State"] ?? "").lowercased()
            let status: String
            if stateRaw == "running" { status = "running" }
            else if stateRaw == "paused" { status = "paused" }
            else if stateRaw == "exited" || stateRaw == "dead" { status = "exited" }
            else { status = "stopped" }
            let st = stats[id] ?? stats[name] ?? (0, 0)

            // Parse labels and compose metadata
            var labelsMap: [String: String] = [:]
            let rawLabels = String(describing: row["Labels"] ?? "")
            for item in rawLabels.split(separator: ",") {
                let parts = item.split(separator: "=", maxSplits: 1)
                if parts.count == 2 {
                    let k = parts[0].trimmingCharacters(in: .whitespaces)
                    let v = parts[1].trimmingCharacters(in: .whitespaces)
                    if !k.isEmpty { labelsMap[k] = v }
                }
            }
            let composeProj = labelsMap["com.docker.compose.project"]
            let composeServ = labelsMap["com.docker.compose.service"]
            var workingDir = labelsMap["com.docker.compose.project.working_dir"]

            // Check mounts if working dir is not in compose labels
            if workingDir == nil || workingDir?.isEmpty == true {
                let mountsStr = String(describing: row["Mounts"] ?? "")
                for mount in mountsStr.split(separator: ",") {
                    let hostPart = mount.split(separator: ":").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
                    if hostPart.hasPrefix("/var/www/") || hostPart.hasPrefix("/home/") || hostPart.hasPrefix("/opt/") {
                        workingDir = hostPart
                        break
                    }
                }
            }

            let rawSize = String(describing: row["Size"] ?? row["size"] ?? "").trimmingCharacters(in: .whitespaces)
            let parsedSize = parseDockerSizeString(rawSize)

            rows.append(DockerContainer(
                id: id,
                name: name,
                image: String(describing: row["Image"] ?? ""),
                status: status,
                ports: parsePorts(String(describing: row["Ports"] ?? "")),
                cpu: status == "running" ? st.0 : 0,
                memory: status == "running" ? st.1 : 0,
                created: String(describing: row["CreatedAt"] ?? row["RunningFor"] ?? "").prefix(19).description,
                projectPath: workingDir,
                branch: nil,
                composeProject: composeProj,
                composeService: composeServ,
                labels: labelsMap,
                size: parsedSize.size,
                sizeBytes: parsedSize.sizeBytes,
                virtualSizeBytes: parsedSize.virtualSizeBytes
            ))
        }
        return rows
    }

    private static func parseDockerSizeString(_ rawSize: String) -> (size: String, sizeBytes: Int64, virtualSizeBytes: Int64) {
        var sizeBytes: Int64 = 0
        var virtBytes: Int64 = 0
        if !rawSize.isEmpty && rawSize != "0B" {
            if rawSize.contains("(") {
                let parts = rawSize.components(separatedBy: "(")
                sizeBytes = Formatters.parseBytes(parts[0])
                if let start = rawSize.range(of: "virtual "), let end = rawSize.range(of: ")", range: start.upperBound..<rawSize.endIndex) {
                    virtBytes = Formatters.parseBytes(String(rawSize[start.upperBound..<end.lowerBound]))
                }
            } else {
                sizeBytes = Formatters.parseBytes(rawSize)
            }
        }
        return (rawSize, sizeBytes, virtBytes > 0 ? virtBytes : sizeBytes)
    }

    private static func parseDockerImages(_ text: String) -> [DockerImageInfo] {
        var rows: [DockerImageInfo] = []
        var seen = Set<String>()
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
                  let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let fullID = String(describing: row["ID"] ?? row["Id"] ?? "")
            let imageID = fullID.replacingOccurrences(of: "sha256:", with: "")
            let shortID = String(imageID.prefix(12))
            let repository = String(describing: row["Repository"] ?? "")
            let tag = String(describing: row["Tag"] ?? "")
            let key = "\(shortID):\(repository):\(tag)"
            guard seen.insert(key).inserted else { continue }
            rows.append(DockerImageInfo(
                id: key,
                imageID: shortID.isEmpty ? key : shortID,
                repository: repository,
                tag: tag,
                size: String(describing: row["Size"] ?? "—"),
                created: String(describing: row["CreatedSince"] ?? row["CreatedAt"] ?? "—")
            ))
        }
        return rows
    }

    private static func parseDockerDiskUsage(_ text: String) -> DockerDiskUsage {
        let parts = text.components(separatedBy: "---JSON---")
        let raw = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? text
        let jsonPart = parts.dropFirst().joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = jsonPart.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return DockerDiskUsage(raw: raw.isEmpty ? text : raw)
        }
        var rows: [DiskUsageRow] = []
        if let arr = obj["rows"] as? [[String: Any]] {
            for r in arr {
                rows.append(DiskUsageRow(
                    type: String(describing: r["type"] ?? ""),
                    size: String(describing: r["size"] ?? "—"),
                    reclaimable: String(describing: r["reclaimable"] ?? "—"),
                    reclaimableBytes: int64Value(r["bytes"]),
                    kept: (r["kept"] as? Bool) ?? ((r["kept"] as? NSNumber)?.boolValue ?? false)
                ))
            }
        }
        return DockerDiskUsage(
            raw: raw,
            junkBytes: int64Value(obj["junk"]),
            volumeBytes: int64Value(obj["volumes"]),
            rows: rows
        )
    }

    private static func int64Value(_ value: Any?) -> Int64 {
        if let n = value as? Int64 { return n }
        if let n = value as? Int { return Int64(n) }
        if let n = value as? Double { return Int64(n) }
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String { return Int64(s) ?? 0 }
        return 0
    }

    private static func parseDockerStats(_ text: String) -> [String: (Double, Int)] {
        var map: [String: (Double, Int)] = [:]
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
                  let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let id = String(describing: row["ID"] ?? row["Container"] ?? "").prefix(12).description
            let name = String(describing: row["Name"] ?? row["Names"] ?? "").replacingOccurrences(of: "/", with: "")
            let cpuStr = String(describing: row["CPUPerc"] ?? row["CPUPercentage"] ?? "0").replacingOccurrences(of: "%", with: "")
            let cpu = Double(cpuStr) ?? 0
            let mem = parseMemMiB(String(describing: row["MemUsage"] ?? row["MemoryUsage"] ?? ""))
            if !id.isEmpty { map[id] = (cpu, mem) }
            if !name.isEmpty { map[name] = (cpu, mem) }
        }
        return map
    }

    private static func parseMemMiB(_ raw: String) -> Int {
        let used = raw.split(separator: "/").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let match = used.range(of: #"^([\d.]+)\s*([KMGT]?i?B)$"#, options: .regularExpression) else { return 0 }
        let s = String(used[match])
        let num = Double(s.split(whereSeparator: { $0.isLetter || $0.isWhitespace }).first.map(String.init) ?? "0") ?? 0
        let unit = s.uppercased()
        if unit.contains("G") { return Int((num * 1024).rounded()) }
        if unit.contains("K") { return Int((num / 1024).rounded()) }
        if unit.contains("T") { return Int((num * 1024 * 1024).rounded()) }
        return Int(num.rounded())
    }

    private static func parsePorts(_ ports: String) -> [String] {
        var out: [String] = []
        for part in ports.split(separator: ",") {
            let p = part.trimmingCharacters(in: .whitespaces)
            if p.isEmpty { continue }
            if let r = p.range(of: #"(\d+)->(\d+)"#, options: .regularExpression) {
                let m = String(p[r]).split(separator: ">")
                if m.count == 2 {
                    let left = m[0].filter(\.isNumber)
                    let right = m[1].filter(\.isNumber)
                    out.append("\(left):\(right)")
                    continue
                }
            }
            out.append(p)
        }
        return Array(Set(out)).sorted()
    }

    private static func parseNginx(_ text: String) -> NginxStatus {
        var map: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { map[String(parts[0])] = String(parts[1]) }
        }
        let out = (map["CONFIG_OUT"] ?? "").replacingOccurrences(of: "|", with: "\n")
        return NginxStatus(
            installed: map["INSTALLED"] == "1",
            running: map["RUNNING"] == "1",
            version: map["VERSION"].flatMap { $0.isEmpty ? nil : $0 },
            workers: Int(map["WORKERS"] ?? "0") ?? 0,
            configOk: map["CONFIG_OK"].map { $0 == "1" },
            configOutput: out.isEmpty ? nil : out,
            message: map["INSTALLED"] == "0" ? out : nil
        )
    }

    private static func parseSites(_ text: String) -> [NginxSite] {
        if text.contains("---FILES---") {
            var sites: [NginxSite] = []
            var seenNames: Set<String> = []
            let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            var inFiles = false
            for line in lines {
                if line == "---FILES---" { inFiles = true; continue }
                guard inFiles, !line.isEmpty else { continue }
                let parts = line.components(separatedBy: ":")
                if parts.count >= 4 {
                    let path = parts[1]
                    let name = parts[2]
                    let enabled = (parts[3] == "1")
                    if !seenNames.contains(name) && name != "." && name != ".." {
                        seenNames.insert(name)
                        sites.append(NginxSite(name: name, enabled: enabled, path: path))
                    }
                }
            }
            if !sites.isEmpty { return sites }
        }

        var section = ""
        var enabled: Set<String> = []
        var available: [String] = []
        var enabledDir = "/etc/nginx/sites-enabled"
        var availableDir = "/etc/nginx/sites-available"
        for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line == "---ENABLED---" { section = "en"; continue }
            if line == "---AVAILABLE---" { section = "av"; continue }
            if line.hasPrefix("ENABLED_DIR=") {
                enabledDir = String(line.dropFirst("ENABLED_DIR=".count)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.hasPrefix("AVAILABLE_DIR=") {
                availableDir = String(line.dropFirst("AVAILABLE_DIR=".count)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.isEmpty { continue }
            if section == "en" { enabled.insert(line) }
            if section == "av" { available.append(line) }
        }
        var names = available
        for e in enabled where !names.contains(e) { names.append(e) }
        return names.filter { $0 != "." && $0 != ".." }.map { name in
            let isEnabled = enabled.contains(name)
            let dir = isEnabled ? enabledDir : availableDir
            return NginxSite(
                name: name,
                enabled: isEnabled,
                path: "\(dir)/\(name)"
            )
        }
    }

    func fetchTaskManagerSnapshot() async throws -> TaskManagerSnapshot {
        let script = #"""
        set +e
        echo "===SYS==="
        if [ -r /proc/meminfo ]; then
          RAM_TOT=$(awk '/MemTotal:/ {print $2}' /proc/meminfo)
          RAM_AVAIL=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)
          echo "RAM_TOTAL=${RAM_TOT:-0}"
          echo "RAM_AVAIL=${RAM_AVAIL:-0}"
        else
          echo "RAM_TOTAL=0"
          echo "RAM_AVAIL=0"
        fi

        NET_RX=0; NET_TX=0
        if [ -r /proc/net/dev ]; then
          eval $(awk 'NR>2 { if ($1 !~ /lo:/) { rx+=$2; tx+=$10 } } END { printf "NET_RX=%s\nNET_TX=%s\n", rx+0, tx+0 }' /proc/net/dev 2>/dev/null)
        fi
        echo "NET_RX=${NET_RX:-0}"
        echo "NET_TX=${NET_TX:-0}"

        DISK_R=0; DISK_W=0
        if [ -r /proc/diskstats ]; then
          eval $(awk '{ r+=$6; w+=$10 } END { printf "DISK_R=%s\nDISK_W=%s\n", (r*512)+0, (w*512)+0 }' /proc/diskstats 2>/dev/null)
        fi
        echo "DISK_READ=${DISK_R:-0}"
        echo "DISK_WRITE=${DISK_W:-0}"

        echo "===PROCS==="
        ps -eo pid,ppid,user,stat,%cpu,%mem,rss,vsz,nlwp,comm,args --no-headers 2>/dev/null || ps -eo pid,ppid,user,stat,%cpu,%mem,rss,vsz,nlwp,comm,args 2>/dev/null
        """#

        let out = try await exec(script, timeout: 15)
        return Self.parseTaskManagerSnapshot(out)
    }

    func killProcess(pid: Int, signal: String = "9") async throws -> String {
        let script = "kill -\(signal) \(pid) 2>&1 || sudo kill -\(signal) \(pid) 2>&1"
        let out = try await exec(script, timeout: 10)
        return out
    }

    func killZombieProcess(pid: Int, ppid: Int) async throws -> String {
        let script = """
        set +e
        kill -CHLD \(ppid) 2>/dev/null || true
        sleep 0.1
        kill -9 \(pid) 2>/dev/null || true
        if [ "\(ppid)" -gt 1 ]; then
          kill -9 \(ppid) 2>/dev/null || true
        fi
        echo "OK"
        """
        let out = try await exec(script, timeout: 10)
        return out
    }

    func batchKillZombies(zombies: [ServerProcess]) async throws -> String {
        guard !zombies.isEmpty else { return "No zombie processes to kill" }
        var script = "set +e\n"
        for z in zombies {
            script += "kill -CHLD \(z.ppid) 2>/dev/null || true\n"
            script += "kill -9 \(z.pid) 2>/dev/null || true\n"
            if z.ppid > 1 {
                script += "kill -9 \(z.ppid) 2>/dev/null || true\n"
            }
        }
        script += "echo \"Done\"\n"
        let out = try await exec(script, timeout: 15)
        return out
    }

    private static func parseTaskManagerSnapshot(_ text: String) -> TaskManagerSnapshot {
        var snapshot = TaskManagerSnapshot()
        var section = ""
        var sysMap: [String: String] = [:]
        var procs: [ServerProcess] = []

        for line in text.split(separator: "\n") {
            let str = String(line).trimmingCharacters(in: .whitespaces)
            if str == "===SYS===" { section = "sys"; continue }
            if str == "===PROCS===" { section = "procs"; continue }

            if section == "sys" {
                let parts = str.split(separator: "=", maxSplits: 1)
                if parts.count == 2 {
                    sysMap[String(parts[0])] = String(parts[1])
                }
            } else if section == "procs" {
                let tokens = str.split(separator: " ", omittingEmptySubsequences: true)
                guard tokens.count >= 10 else { continue }
                guard let pid = Int(tokens[0]), let ppid = Int(tokens[1]) else { continue }
                let user = String(tokens[2])
                let stat = String(tokens[3])
                let cpu = Double(tokens[4]) ?? 0.0
                let memPct = Double(tokens[5]) ?? 0.0
                let rss = Int64(tokens[6]) ?? 0
                let vsz = Int64(tokens[7]) ?? 0
                let threads = Int(tokens[8]) ?? 1
                let comm = String(tokens[9])
                let args = tokens.count > 10 ? tokens[10...].joined(separator: " ") : comm

                let proc = ServerProcess(
                    pid: pid,
                    ppid: ppid,
                    user: user,
                    stat: stat,
                    cpu: cpu,
                    memoryPercent: memPct,
                    rssBytes: rss * 1024,
                    vszBytes: vsz * 1024,
                    threads: threads,
                    name: comm,
                    command: args
                )
                procs.append(proc)
            }
        }

        let ramTotalKB = Int64(sysMap["RAM_TOTAL"] ?? "0") ?? 0
        let ramAvailKB = Int64(sysMap["RAM_AVAIL"] ?? "0") ?? 0
        let ramTotalBytes = ramTotalKB * 1024
        let ramAvailBytes = ramAvailKB * 1024
        let ramUsedBytes = max(0, ramTotalBytes - ramAvailBytes)
        let ramPct = ramTotalBytes > 0 ? (Double(ramUsedBytes) / Double(ramTotalBytes)) * 100.0 : 0.0

        let totalCpu = procs.reduce(0.0) { $0 + $1.cpu }
        let zombieCount = procs.filter { $0.isZombie }.count

        snapshot.processes = procs
        snapshot.totalCpu = min(100.0, totalCpu)
        snapshot.totalRamPercent = ramPct
        snapshot.ramTotalBytes = ramTotalBytes
        snapshot.ramUsedBytes = ramUsedBytes
        snapshot.totalProcessesCount = procs.count
        snapshot.zombieCount = zombieCount
        snapshot.timestamp = Date()

        return snapshot
    }

    // MARK: - MongoDB Backup & Restore Operations

    func backupMongoDatabase(containerID: String, dbName: String, username: String, password: String, authDB: String) async throws -> String {
        let cid = containerID.replacingOccurrences(of: "'", with: "'\\''")
        let db = dbName.replacingOccurrences(of: "'", with: "'\\''")
        let user = username.replacingOccurrences(of: "'", with: "'\\''")
        let pass = password.replacingOccurrences(of: "'", with: "'\\''")
        let auth = (authDB.isEmpty ? "admin" : authDB).replacingOccurrences(of: "'", with: "'\\''")

        let dbLabel = (db.isEmpty || db == "All Databases" || db == "all") ? "all" : db.replacingOccurrences(of: " ", with: "_")
        let cleanLabel = dbLabel.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let safeLabel = cleanLabel.isEmpty ? "all" : cleanLabel

        let script = """
        set +e
        DIR="/var/www/serverLogs/mongo_backups"
        mkdir -p "$DIR" 2>/dev/null || sudo -n mkdir -p "$DIR" 2>/dev/null || true
        chmod 777 "$DIR" 2>/dev/null || sudo -n chmod 777 "$DIR" 2>/dev/null || true
        if [ ! -d "$DIR" ] || [ ! -w "$DIR" ]; then
            DIR="$HOME/mongo_backups"
            mkdir -p "$DIR" 2>/dev/null
        fi
        if [ ! -d "$DIR" ]; then
            echo "ERR=Backup directory could not be created or is not writable."
            exit 0
        fi

        TS=$(date +%Y%m%d_%H%M%S)
        FILE="dump_\(safeLabel)_${TS}.tar.gz"
        OUTPATH="$DIR/$FILE"
        LOGFILE="/tmp/sctl_mongodump_$$.log"

        if ! docker exec '\(cid)' sh -c 'command -v mongodump' < /dev/null >/dev/null 2>&1; then
            echo "ERR=mongodump is not installed inside container '\(cid)'. Please install mongodb-database-tools."
            exit 0
        fi

        docker exec \
          -e SCTL_MONGO_USER='\(user)' \
          -e SCTL_MONGO_PASS='\(pass)' \
          -e SCTL_MONGO_AUTH='\(auth)' \
          -e SCTL_MONGO_DB='\(db)' \
          '\(cid)' sh -c '
            DB_ARG=""
            if [ -n "$SCTL_MONGO_DB" ] && [ "$SCTL_MONGO_DB" != "All Databases" ] && [ "$SCTL_MONGO_DB" != "all" ]; then
              DB_ARG="--db $SCTL_MONGO_DB"
            fi
            if [ -n "$SCTL_MONGO_USER" ]; then
              exec mongodump -u "$SCTL_MONGO_USER" -p "$SCTL_MONGO_PASS" --authenticationDatabase "$SCTL_MONGO_AUTH" $DB_ARG --archive --gzip
            else
              exec mongodump $DB_ARG --archive --gzip
            fi
        ' < /dev/null > "$OUTPATH" 2> "$LOGFILE"
        ST=$?

        SZ=$(stat -c%s "$OUTPATH" 2>/dev/null || stat -f%z "$OUTPATH" 2>/dev/null || echo 0)

        # A valid gzip stream with an archive header is typically > 100 bytes.
        if [ $ST -ne 0 ] || [ "$SZ" -le 100 ]; then
            ERRMSG=$(grep -Ei "error|failed|exception|requires authentication|unauthorized|AuthenticationFailed" "$LOGFILE" 2>/dev/null | tail -n 2 | tr '\\n' ' ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            if [ -z "$ERRMSG" ]; then
                ERRMSG=$(cat "$LOGFILE" 2>/dev/null | tail -n 3 | tr '\\n' ' ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            fi
            rm -f "$OUTPATH" "$LOGFILE" 2>/dev/null
            if [ -z "$ERRMSG" ]; then
                ERRMSG="mongodump exited with code $ST and produced an empty archive"
            fi
            echo "ERR=$ERRMSG"
            exit 0
        fi

        rm -f "$LOGFILE" 2>/dev/null
        echo "BACKUP_SUCCESS=$OUTPATH"
        """

        let res = await execAllowFail(script, timeout: 180)
        let combined = (res.stdout + "\n" + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)

        if combined.contains("BACKUP_SUCCESS=") {
            let path = combined.components(separatedBy: "BACKUP_SUCCESS=").last?
                .components(separatedBy: "\n").first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !path.isEmpty {
                return path
            }
        }

        if combined.contains("ERR=") {
            let err = combined.components(separatedBy: "ERR=").last?
                .components(separatedBy: "\n").first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !err.isEmpty {
                throw RemoteError.failed(err)
            }
        }

        if res.status != 0 {
            let msg = res.stderr.isEmpty ? res.stdout : res.stderr
            throw RemoteError.failed(msg.isEmpty ? "Backup failed with exit code \(res.status)" : msg)
        }

        throw RemoteError.failed("Backup failed: \(combined)")
    }

    func restoreMongoDatabase(containerID: String, backupPath: String, targetDB: String, username: String, password: String, authDB: String) async throws -> String {
        let cid = containerID.replacingOccurrences(of: "'", with: "'\\''")
        let path = backupPath.replacingOccurrences(of: "'", with: "'\\''")
        let db = targetDB.replacingOccurrences(of: "'", with: "'\\''")
        let user = username.replacingOccurrences(of: "'", with: "'\\''")
        let pass = password.replacingOccurrences(of: "'", with: "'\\''")
        let auth = (authDB.isEmpty ? "admin" : authDB).replacingOccurrences(of: "'", with: "'\\''")

        let script = """
        set +e
        if [ ! -f '\(path)' ]; then
            echo "ERR=Backup file not found at \(path)"
            exit 0
        fi

        SZ=$(stat -c%s '\(path)' 2>/dev/null || stat -f%z '\(path)' 2>/dev/null || echo 0)
        if [ "$SZ" -le 100 ]; then
            echo "ERR=Cannot restore: backup file is empty ($SZ bytes). Please delete this backup and create a valid one."
            exit 0
        fi

        LOGFILE="/tmp/sctl_mongorestore_$$.log"

        if ! docker exec '\(cid)' sh -c 'command -v mongorestore' < /dev/null >/dev/null 2>&1; then
            echo "ERR=mongorestore is not installed inside container '\(cid)'. Please install mongodb-database-tools."
            exit 0
        fi

        docker exec -i \
          -e SCTL_MONGO_USER='\(user)' \
          -e SCTL_MONGO_PASS='\(pass)' \
          -e SCTL_MONGO_AUTH='\(auth)' \
          -e SCTL_MONGO_TARGET_DB='\(db)' \
          '\(cid)' sh -c '
            NS_ARG=""
            if [ -n "$SCTL_MONGO_TARGET_DB" ] && [ "$SCTL_MONGO_TARGET_DB" != "All Databases" ] && [ "$SCTL_MONGO_TARGET_DB" != "all" ]; then
              NS_ARG="--nsInclude=$SCTL_MONGO_TARGET_DB.*"
            fi
            if [ -n "$SCTL_MONGO_USER" ]; then
              exec mongorestore -u "$SCTL_MONGO_USER" -p "$SCTL_MONGO_PASS" --authenticationDatabase "$SCTL_MONGO_AUTH" $NS_ARG --archive --gzip --drop
            else
              exec mongorestore $NS_ARG --archive --gzip --drop
            fi
        ' < '\(path)' > "$LOGFILE" 2>&1
        ST=$?

        # Fallback: if archive was uncompressed, retry without --gzip
        if [ $ST -ne 0 ] && grep -Ei "gzip|header" "$LOGFILE" >/dev/null 2>&1; then
            docker exec -i \
              -e SCTL_MONGO_USER='\(user)' \
              -e SCTL_MONGO_PASS='\(pass)' \
              -e SCTL_MONGO_AUTH='\(auth)' \
              -e SCTL_MONGO_TARGET_DB='\(db)' \
              '\(cid)' sh -c '
                NS_ARG=""
                if [ -n "$SCTL_MONGO_TARGET_DB" ] && [ "$SCTL_MONGO_TARGET_DB" != "All Databases" ] && [ "$SCTL_MONGO_TARGET_DB" != "all" ]; then
                  NS_ARG="--nsInclude=$SCTL_MONGO_TARGET_DB.*"
                fi
                if [ -n "$SCTL_MONGO_USER" ]; then
                  exec mongorestore -u "$SCTL_MONGO_USER" -p "$SCTL_MONGO_PASS" --authenticationDatabase "$SCTL_MONGO_AUTH" $NS_ARG --archive --drop
                else
                  exec mongorestore $NS_ARG --archive --drop
                fi
            ' < '\(path)' > "$LOGFILE" 2>&1
            ST=$?
        fi

        if [ $ST -eq 0 ]; then
            rm -f "$LOGFILE" 2>/dev/null
            echo "RESTORE_SUCCESS"
        else
            ERRMSG=$(grep -Ei "error|failed|exception|requires authentication|unauthorized|AuthenticationFailed" "$LOGFILE" 2>/dev/null | tail -n 2 | tr '\\n' ' ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            if [ -z "$ERRMSG" ]; then
                ERRMSG=$(cat "$LOGFILE" 2>/dev/null | tail -n 3 | tr '\\n' ' ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            fi
            rm -f "$LOGFILE" 2>/dev/null
            echo "ERR=Restoration failed (code $ST): $ERRMSG"
        fi
        """

        let res = await execAllowFail(script, timeout: 180)
        let combined = (res.stdout + "\n" + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)

        if combined.contains("RESTORE_SUCCESS") {
            return "Database restoration complete."
        }
        if combined.contains("ERR=") {
            let err = combined.components(separatedBy: "ERR=").last?
                .components(separatedBy: "\n").first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !err.isEmpty {
                throw RemoteError.failed(err)
            }
        }
        if res.status != 0 {
            let msg = res.stderr.isEmpty ? res.stdout : res.stderr
            throw RemoteError.failed(msg.isEmpty ? "Restoration failed with exit code \(res.status)" : msg)
        }
        throw RemoteError.failed("Restoration failed: \(combined)")
    }

    func listMongoBackups() async throws -> [MongoBackupItem] {
        let script = """
        set +e
        DIRS="/var/www/serverLogs/mongo_backups $HOME/mongo_backups"
        echo "===BACKUPS==="
        for d in $DIRS; do
            [ -d "$d" ] || continue
            for f in "$d"/*.tar.gz "$d"/*.gz "$d"/*.dump; do
                [ -e "$f" ] || continue
                fname=$(basename "$f")
                sz=$(stat -c%s "$f" 2>/dev/null || stat -f%z "$f" 2>/dev/null || echo 0)
                mtime=$(date -r "$f" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || stat -c "%y" "$f" 2>/dev/null | cut -d'.' -f1 || echo "")
                echo "$fname|$sz|$mtime|$f"
            done
        done
        """

        let out = try await exec(script, timeout: 15)
        var backups: [MongoBackupItem] = []
        var inSection = false
        var seenPaths = Set<String>()
        for line in out.split(separator: "\n") {
            let str = String(line).trimmingCharacters(in: .whitespaces)
            if str == "===BACKUPS===" { inSection = true; continue }
            if inSection {
                let parts = str.components(separatedBy: "|")
                if parts.count >= 4 {
                    let fname = parts[0]
                    let sz = Int64(parts[1]) ?? 0
                    let mtime = parts[2]
                    let fullPath = parts[3]
                    if seenPaths.contains(fullPath) { continue }
                    seenPaths.insert(fullPath)

                    var dbName = "All Databases"
                    if fname.hasPrefix("dump_") {
                        let sub = fname.dropFirst(5)
                        if let firstUnderscore = sub.firstIndex(of: "_") {
                            let parsed = String(sub[..<firstUnderscore])
                            dbName = (parsed.isEmpty || parsed == "all") ? "All Databases" : parsed
                        }
                    }
                    backups.append(MongoBackupItem(name: fname, databaseName: dbName, sizeBytes: sz, createdAt: mtime, fullPath: fullPath))
                }
            }
        }
        return backups.sorted(by: { $0.createdAt > $1.createdAt })
    }

    func deleteMongoBackup(filePath: String) async throws {
        let path = filePath.replacingOccurrences(of: "'", with: "'\\''")
        let script = "rm -f '\(path)' 2>/dev/null || sudo -n rm -f '\(path)' 2>&1"
        _ = try await exec(script, timeout: 10)
    }

    // MARK: - MongoDB Performance Investigation Operations

    func fetchMongoPerformanceStats(containerID: String, dbName: String, username: String, password: String, authDB: String) async throws -> MongoPerformanceStats {
        let targetDB = dbName.isEmpty ? "admin" : dbName
        let safeDB = targetDB.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        let js = """
        \(Self.mongoDumpJS)
        var d = db.getSiblingDB('\(safeDB)');
        var adminDB = db.getSiblingDB('admin');
        var status = {};
        try { status = adminDB.serverStatus() || {}; } catch(e) {
            try { status = d.serverStatus() || {}; } catch(e2) {}
        }
        var prof = {};
        try { prof = d.getProfilingStatus() || {}; } catch(e) {}
        var totalOps = 0;
        if (status.opcounters) {
            totalOps = (status.opcounters.insert || 0) + (status.opcounters.query || 0) + (status.opcounters.update || 0) + (status.opcounters.delete || 0);
        }
        var res = {
            currentConnections: (status.connections && status.connections.current) ? status.connections.current : 0,
            availableConnections: (status.connections && status.connections.available) ? status.connections.available : 0,
            totalOps: totalOps,
            memoryResidentMB: (status.mem && status.mem.resident) ? status.mem.resident : 0,
            memoryVirtualMB: (status.mem && status.mem.virtual) ? status.mem.virtual : 0,
            profilingLevel: (prof.was !== undefined) ? prof.was : 0,
            slowms: (prof.slowms !== undefined) ? prof.slowms : 100
        };
        dump(res);
        """

        let obj = try await mongoEval(container: containerID, javascript: js, username: username, password: password, authDB: authDB, timeout: 20)
        var perf = MongoPerformanceStats()

        if let dict = obj as? [String: Any] {
            perf.currentConnections = dict["currentConnections"] as? Int ?? 0
            perf.availableConnections = dict["availableConnections"] as? Int ?? 0
            perf.totalOps = dict["totalOps"] as? Int ?? 0
            perf.memoryResidentMB = dict["memoryResidentMB"] as? Int ?? 0
            perf.memoryVirtualMB = dict["memoryVirtualMB"] as? Int ?? 0
            perf.profilingLevel = dict["profilingLevel"] as? Int ?? 0
            perf.slowms = dict["slowms"] as? Int ?? 100
        }

        // Fetch slow queries from system.profile & index usage stats
        perf.slowQueries = (try? await fetchMongoSlowQueries(containerID: containerID, dbName: dbName, username: username, password: password, authDB: authDB)) ?? []
        perf.indexes = (try? await fetchMongoIndexStats(containerID: containerID, dbName: dbName, username: username, password: password, authDB: authDB)) ?? []

        return perf
    }

    func fetchMongoSlowQueries(containerID: String, dbName: String, username: String, password: String, authDB: String) async throws -> [MongoSlowQueryItem] {
        let targetDB = dbName.isEmpty ? "admin" : dbName
        let safeDB = targetDB.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        let js = """
        \(Self.mongoDumpJS)
        var d = db.getSiblingDB('\(safeDB)');
        var cleaned = [];
        try {
            var colNames = d.getCollectionNames();
            if (colNames.indexOf('system.profile') !== -1) {
                var docs = d.getCollection('system.profile').find().sort({ ts: -1 }).limit(30).toArray();
                cleaned = docs.map(function(d) {
                    return {
                        op: d.op || 'query',
                        ns: d.ns || '',
                        command: JSON.stringify(d.command || d.query || {}),
                        millis: d.millis || 0,
                        docsExamined: d.docsExamined || 0,
                        keysExamined: d.keysExamined || 0,
                        planSummary: d.planSummary || '',
                        timestamp: d.ts ? (d.ts.toISOString ? d.ts.toISOString() : String(d.ts)) : new Date().toISOString()
                    };
                });
            }
        } catch(e) {}
        dump(cleaned);
        """

        let obj = try await mongoEval(container: containerID, javascript: js, username: username, password: password, authDB: authDB, timeout: 20)
        var items: [MongoSlowQueryItem] = []
        if let arr = obj as? [[String: Any]] {
            for dict in arr {
                items.append(MongoSlowQueryItem(
                    op: dict["op"] as? String ?? "query",
                    ns: dict["ns"] as? String ?? "",
                    command: dict["command"] as? String ?? "{}",
                    millis: dict["millis"] as? Int ?? 0,
                    docsExamined: dict["docsExamined"] as? Int ?? 0,
                    keysExamined: dict["keysExamined"] as? Int ?? 0,
                    planSummary: dict["planSummary"] as? String ?? "",
                    timestamp: dict["timestamp"] as? String ?? ""
                ))
            }
        }
        return items
    }

    func setMongoProfiling(containerID: String, dbName: String, level: Int, slowms: Int, username: String, password: String, authDB: String) async throws -> String {
        let targetDB = dbName.isEmpty ? "admin" : dbName
        let safeDB = targetDB.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        let js = """
        \(Self.mongoDumpJS)
        var d = db.getSiblingDB('\(safeDB)');
        var res = d.setProfilingLevel(\(level), { slowms: \(slowms) });
        dump(res);
        """

        let obj = try await mongoEval(container: containerID, javascript: js, username: username, password: password, authDB: authDB, timeout: 20)
        if let dict = obj as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: dict, options: .prettyPrinted),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return String(describing: obj)
    }

    func fetchMongoIndexStats(containerID: String, dbName: String, username: String, password: String, authDB: String) async throws -> [MongoIndexInfo] {
        let targetDB = dbName.isEmpty ? "admin" : dbName
        let safeDB = targetDB.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        let js = """
        \(Self.mongoDumpJS)
        var d = db.getSiblingDB('\(safeDB)');
        var res = [];
        try {
            var colNames = d.getCollectionNames();
            for (var i = 0; i < colNames.length; i++) {
                var c = colNames[i];
                if (c.indexOf('system.') === 0) continue;
                try {
                    var stats = d.getCollection(c).aggregate([{ $indexStats: {} }]).toArray();
                    for (var j = 0; j < stats.length; j++) {
                        var st = stats[j];
                        res.push({
                            name: c + '.' + (st.name || ''),
                            keyPattern: JSON.stringify(st.key || {}),
                            sizeBytes: 0,
                            accesses: (st.accesses && st.accesses.ops) ? st.accesses.ops : 0
                        });
                    }
                } catch(eInner) {}
            }
        } catch(eOuter) {}
        dump(res);
        """

        let obj = try await mongoEval(container: containerID, javascript: js, username: username, password: password, authDB: authDB, timeout: 20)
        var items: [MongoIndexInfo] = []
        if let arr = obj as? [[String: Any]] {
            for dict in arr {
                items.append(MongoIndexInfo(
                    name: dict["name"] as? String ?? "",
                    keyPattern: dict["keyPattern"] as? String ?? "{}",
                    sizeBytes: Int64(dict["sizeBytes"] as? Int ?? 0),
                    accesses: dict["accesses"] as? Int ?? 0
                ))
            }
        }
        return items
    }

    // MARK: - Advanced MongoDB Compass-Grade Operations

    func mongoExplain(
        container: String,
        database: String,
        collection: String,
        query: String,
        sort: String = "{}",
        username: String,
        password: String,
        authDB: String
    ) async throws -> MongoExplainResult {
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = sort.trimmingCharacters(in: .whitespacesAndNewlines)
        let qJSON = Self.jsString(q.isEmpty ? "{}" : q)
        let sJSON = Self.jsString(s.isEmpty ? "{}" : s)

        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const c = d.getCollection("\(colName)");
        let q = {};
        let s = {};
        try { q = (typeof EJSON !== 'undefined' ? EJSON.parse : JSON.parse)("\(qJSON)"); } catch(e){}
        try { s = (typeof EJSON !== 'undefined' ? EJSON.parse : JSON.parse)("\(sJSON)"); } catch(e){}
        let cur = c.find(q);
        if (s && Object.keys(s).length > 0) cur = cur.sort(s);
        const exp = cur.explain("executionStats");
        dump(exp);
        """

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB, timeout: 30)
        guard let map = obj as? [String: Any] else {
            throw RemoteError.parse("Could not parse explain output")
        }

        var result = MongoExplainResult()
        result.rawPlanJSON = Self.prettyJSON(map)

        let stats = map["executionStats"] as? [String: Any] ?? [:]
        result.executionTimeMillis = stats["executionTimeMillis"] as? Int ?? 0
        result.totalDocsExamined = stats["totalDocsExamined"] as? Int ?? 0
        result.nReturned = stats["nReturned"] as? Int ?? 0
        result.totalKeysExamined = stats["totalKeysExamined"] as? Int ?? 0

        // Traverse execution stages
        var stageNames: [String] = []
        var detectedIndex: String? = nil
        var detectedBounds: String? = nil

        func walkStage(_ stageDict: [String: Any]) {
            if let st = stageDict["stage"] as? String {
                stageNames.append(st)
                if st == "IXSCAN", let idx = stageDict["indexName"] as? String {
                    detectedIndex = idx
                    if let bounds = stageDict["indexBounds"] as? [String: Any] {
                        detectedBounds = Self.prettyJSON(bounds)
                    }
                }
            }
            if let input = stageDict["inputStage"] as? [String: Any] {
                walkStage(input)
            }
            if let inputs = stageDict["inputStages"] as? [[String: Any]] {
                for inp in inputs { walkStage(inp) }
            }
        }

        if let rootStage = stats["executionStages"] as? [String: Any] {
            walkStage(rootStage)
        }

        result.stage = stageNames.joined(separator: " → ")
        if result.stage.isEmpty {
            if let qp = map["queryPlanner"] as? [String: Any],
               let wp = qp["winningPlan"] as? [String: Any] {
                walkStage(wp)
                result.stage = stageNames.joined(separator: " → ")
            }
        }
        result.indexName = detectedIndex
        result.indexBounds = detectedBounds
        if stageNames.contains("SORT") {
            result.sortStage = "SORT (In-Memory)"
        }

        // Suggestions / Advisor Engine
        var suggestions: [MongoQuerySuggestion] = []

        var filterKeys: [String] = []
        if let qData = q.data(using: .utf8),
           let qDict = try? JSONSerialization.jsonObject(with: qData) as? [String: Any] {
            filterKeys = Array(qDict.keys).filter { !$0.hasPrefix("$") && $0 != "_id" }
        }
        var sortKeys: [String] = []
        if let sData = s.data(using: .utf8),
           let sDict = try? JSONSerialization.jsonObject(with: sData) as? [String: Any] {
            sortKeys = Array(sDict.keys).filter { !$0.hasPrefix("$") }
        }

        // 1. COLLSCAN Detection
        if stageNames.contains("COLLSCAN") {
            var suggestedDict: [String: Int] = [:]
            for k in filterKeys { suggestedDict[k] = 1 }
            for k in sortKeys { if suggestedDict[k] == nil { suggestedDict[k] = 1 } }

            let indexCmd: String?
            if !suggestedDict.isEmpty,
               let enc = try? JSONSerialization.data(withJSONObject: suggestedDict, options: [.sortedKeys]),
               let encStr = String(data: enc, encoding: .utf8) {
                indexCmd = encStr
            } else {
                indexCmd = nil
            }

            suggestions.append(MongoQuerySuggestion(
                kind: .warning,
                title: "Full Collection Scan (COLLSCAN)",
                message: "MongoDB scanned all \(result.totalDocsExamined) documents sequentially because no suitable index was found. This causes high CPU and slow disk I/O.",
                suggestedIndexKeys: indexCmd
            ))
        }

        // 2. In-Memory Sort Warning
        if stageNames.contains("SORT") {
            var suggestedSortDict: [String: Int] = [:]
            for k in filterKeys { suggestedSortDict[k] = 1 }
            for k in sortKeys { suggestedSortDict[k] = 1 }
            let sortIndexCmd: String?
            if !suggestedSortDict.isEmpty,
               let enc = try? JSONSerialization.data(withJSONObject: suggestedSortDict, options: [.sortedKeys]),
               let encStr = String(data: enc, encoding: .utf8) {
                sortIndexCmd = encStr
            } else {
                sortIndexCmd = nil
            }

            suggestions.append(MongoQuerySuggestion(
                kind: .warning,
                title: "Unindexed In-Memory Sort",
                message: "Sorting without an index consumes RAM. If sorted results exceed 100MB, the query will abort with a memory limit error.",
                suggestedIndexKeys: sortIndexCmd
            ))
        }

        // 3. High Scan Ratio
        if result.totalDocsExamined > 0 && result.nReturned > 0 && result.totalDocsExamined > (result.nReturned * 2) {
            let ratio = Double(result.totalDocsExamined) / Double(max(1, result.nReturned))
            suggestions.append(MongoQuerySuggestion(
                kind: .recommendation,
                title: "High Scan-to-Return Ratio (\(String(format: "%.1f", ratio))x)",
                message: "MongoDB examined \(result.totalDocsExamined) documents but only \(result.nReturned) matched. A tighter index on the query criteria will reduce disk reads.",
                suggestedIndexKeys: nil
            ))
        }

        // 4. Optimal Scan
        if stageNames.contains("IXSCAN") && !stageNames.contains("COLLSCAN") {
            suggestions.append(MongoQuerySuggestion(
                kind: .info,
                title: "Optimal Index Scan (IXSCAN)",
                message: "Query used index '\(detectedIndex ?? "active index")'. Examined \(result.totalKeysExamined) keys to return \(result.nReturned) documents.",
                suggestedIndexKeys: nil
            ))
        }

        result.suggestions = suggestions
        return result
    }

    func mongoListCollectionIndexes(
        container: String,
        database: String,
        collection: String,
        username: String,
        password: String,
        authDB: String
    ) async throws -> [MongoIndexDetail] {
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)

        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const c = d.getCollection("\(colName)");
        let idxs = [];
        try { idxs = c.getIndexes(); } catch(e){}
        let stats = [];
        try { stats = c.aggregate([ { $indexStats: {} } ]).toArray(); } catch(e){}
        let collStats = {};
        try { collStats = d.command({ collStats: "\(colName)" }); } catch(e){}
        const sizes = (collStats && collStats.indexSizes) ? collStats.indexSizes : {};

        const res = idxs.map(i => {
            const stat = stats.find(s => s.name === i.name) || {};
            return {
                name: i.name,
                keyPattern: JSON.stringify(i.key || {}),
                isUnique: !!i.unique,
                isSparse: !!i.sparse,
                isTTL: !!(i.expireAfterSeconds !== undefined),
                ttlSeconds: i.expireAfterSeconds || 0,
                sizeBytes: sizes[i.name] || 0,
                accesses: (stat.accesses && stat.accesses.ops) ? stat.accesses.ops : 0
            };
        });
        dump(res);
        """

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        guard let arr = obj as? [[String: Any]] else { return [] }
        return arr.map { dict in
            MongoIndexDetail(
                name: dict["name"] as? String ?? "",
                keyPattern: dict["keyPattern"] as? String ?? "{}",
                isUnique: dict["isUnique"] as? Bool ?? false,
                isSparse: dict["isSparse"] as? Bool ?? false,
                isTTL: dict["isTTL"] as? Bool ?? false,
                ttlSeconds: dict["ttlSeconds"] as? Int,
                sizeBytes: Int64(dict["sizeBytes"] as? Int ?? 0),
                accesses: dict["accesses"] as? Int ?? 0
            )
        }
    }

    func mongoCreateIndex(
        container: String,
        database: String,
        collection: String,
        keysJSON: String,
        unique: Bool = false,
        sparse: Bool = false,
        ttlSeconds: Int? = nil,
        username: String,
        password: String,
        authDB: String
    ) async throws -> String {
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)
        let k = keysJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        let kJSON = Self.jsString(k.isEmpty ? "{}" : k)

        var opt: [String: Any] = [:]
        if unique { opt["unique"] = true }
        if sparse { opt["sparse"] = true }
        if let ttl = ttlSeconds, ttl > 0 { opt["expireAfterSeconds"] = ttl }
        let optData = (try? JSONSerialization.data(withJSONObject: opt)) ?? Data("{}".utf8)
        let optJSON = Self.jsString(String(data: optData, encoding: .utf8) ?? "{}")

        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const c = d.getCollection("\(colName)");
        const keys = JSON.parse("\(kJSON)");
        const options = JSON.parse("\(optJSON)");
        const name = c.createIndex(keys, options);
        dump({ success: true, indexName: name });
        """

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        if let map = obj as? [String: Any], let name = map["indexName"] as? String {
            return name
        }
        return "Index created"
    }

    func mongoDropIndex(
        container: String,
        database: String,
        collection: String,
        indexName: String,
        username: String,
        password: String,
        authDB: String
    ) async throws -> String {
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)
        let idx = Self.jsString(indexName)

        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const c = d.getCollection("\(colName)");
        const res = c.dropIndex("\(idx)");
        dump(res);
        """

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        return Self.prettyJSON(obj)
    }

    func mongoAnalyzeSchema(
        container: String,
        database: String,
        collection: String,
        sampleSize: Int = 100,
        username: String,
        password: String,
        authDB: String
    ) async throws -> (totalSampled: Int, fields: [MongoSchemaField]) {
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)
        let size = max(10, min(sampleSize, 300))

        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const c = d.getCollection("\(colName)");
        let docs = [];
        try { docs = c.aggregate([{ $sample: { size: \(size) } }]).toArray(); } catch(e) {
            docs = c.find().limit(\(size)).toArray();
        }
        const total = docs.length;
        const fieldMap = {};

        function getType(val) {
            if (val === null) return "Null";
            if (val === undefined) return "Undefined";
            if (Array.isArray(val)) return "Array";
            if (val instanceof Date) return "Date";
            if (val && (val._bsontype === "ObjectID" || val.$oid)) return "ObjectId";
            if (typeof val === 'number') return Number.isInteger(val) ? "Int32" : "Double";
            if (typeof val === 'boolean') return "Boolean";
            if (typeof val === 'string') return "String";
            if (typeof val === 'object') return "Object";
            return typeof val;
        }

        function analyzeDoc(doc, prefix) {
            if (!doc || typeof doc !== 'object') return;
            for (const k of Object.keys(doc)) {
                const fullKey = prefix ? prefix + "." + k : k;
                const val = doc[k];
                const t = getType(val);
                if (!fieldMap[fullKey]) {
                    fieldMap[fullKey] = { name: fullKey, count: 0, types: {}, samples: [] };
                }
                fieldMap[fullKey].count++;
                fieldMap[fullKey].types[t] = (fieldMap[fullKey].types[t] || 0) + 1;
                if (fieldMap[fullKey].samples.length < 3 && val !== null && val !== undefined) {
                    const sampleStr = typeof val === 'object' ? JSON.stringify(val).slice(0, 50) : String(val).slice(0, 50);
                    if (!fieldMap[fullKey].samples.includes(sampleStr)) {
                        fieldMap[fullKey].samples.push(sampleStr);
                    }
                }
                if (t === "Object" && prefix.split(".").length < 3) {
                    analyzeDoc(val, fullKey);
                }
            }
        }

        for (const doc of docs) {
            analyzeDoc(doc, "");
        }

        const fields = Object.values(fieldMap).map(f => {
            const typeList = Object.keys(f.types).map(t => ({
                type: t,
                count: f.types[t],
                percentage: (f.types[t] / f.count) * 100
            }));
            return {
                name: f.name,
                totalCount: f.count,
                presencePercentage: (f.count / Math.max(1, total)) * 100,
                types: typeList,
                sampleValues: f.samples
            };
        });
        fields.sort((a,b) => b.totalCount - a.totalCount);
        dump({ totalSampled: total, fields: fields });
        """

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB, timeout: 45)
        guard let map = obj as? [String: Any] else { return (0, []) }
        let total = map["totalSampled"] as? Int ?? 0
        let rawFields = map["fields"] as? [[String: Any]] ?? []

        let fields: [MongoSchemaField] = rawFields.map { f in
            let rawTypes = f["types"] as? [[String: Any]] ?? []
            let types: [MongoSchemaFieldType] = rawTypes.map { t in
                MongoSchemaFieldType(
                    type: t["type"] as? String ?? "Unknown",
                    percentage: t["percentage"] as? Double ?? 0.0,
                    count: t["count"] as? Int ?? 0
                )
            }
            return MongoSchemaField(
                name: f["name"] as? String ?? "",
                types: types,
                presencePercentage: f["presencePercentage"] as? Double ?? 0.0,
                totalCount: f["totalCount"] as? Int ?? 0,
                sampleValues: f["sampleValues"] as? [String] ?? []
            )
        }
        return (total, fields)
    }

    func mongoInsertDocument(
        container: String,
        database: String,
        collection: String,
        docJSON: String,
        username: String,
        password: String,
        authDB: String
    ) async throws -> String {
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)
        let raw = docJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = raw.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: data)) != nil else {
            throw RemoteError.failed("Document must be valid JSON")
        }
        let docStr = Self.jsString(raw)

        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const c = d.getCollection("\(colName)");
        const doc = (typeof EJSON !== 'undefined' ? EJSON.parse : JSON.parse)("\(docStr)");
        let res;
        if (Array.isArray(doc)) {
            res = c.insertMany(doc);
        } else {
            res = c.insertOne(doc);
        }
        dump(res);
        """

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        return Self.prettyJSON(obj)
    }

    func mongoUpdateDocument(
        container: String,
        database: String,
        collection: String,
        idString: String,
        docJSON: String,
        username: String,
        password: String,
        authDB: String
    ) async throws -> String {
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)
        let idVal = Self.jsString(idString)
        let raw = docJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        let docStr = Self.jsString(raw)

        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const c = d.getCollection("\(colName)");
        let idFilter = { _id: "\(idVal)" };
        try { idFilter = { _id: ObjectId("\(idVal)") }; } catch(e){}
        const replacement = (typeof EJSON !== 'undefined' ? EJSON.parse : JSON.parse)("\(docStr)");
        delete replacement._id;
        const res = c.replaceOne(idFilter, replacement);
        dump(res);
        """

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        return Self.prettyJSON(obj)
    }

    func mongoDeleteDocument(
        container: String,
        database: String,
        collection: String,
        idString: String,
        username: String,
        password: String,
        authDB: String
    ) async throws -> String {
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)
        let idVal = Self.jsString(idString)

        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        const c = d.getCollection("\(colName)");
        let idFilter = { _id: "\(idVal)" };
        try { idFilter = { _id: ObjectId("\(idVal)") }; } catch(e){}
        const res = c.deleteOne(idFilter);
        dump(res);
        """

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        return Self.prettyJSON(obj)
    }

    func mongoCollectionStats(
        container: String,
        database: String,
        collection: String,
        username: String,
        password: String,
        authDB: String
    ) async throws -> MongoCollectionStats {
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)

        let js = """
        \(Self.mongoDumpJS)
        const d = db.getSiblingDB("\(dbName)");
        let st = {};
        try { st = d.command({ collStats: "\(colName)" }); } catch(e){}
        dump(st);
        """

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        guard let map = obj as? [String: Any] else { return MongoCollectionStats() }

        var stats = MongoCollectionStats()
        stats.count = map["count"] as? Int ?? 0
        stats.sizeBytes = Int64(map["size"] as? Int ?? 0)
        stats.storageSizeBytes = Int64(map["storageSize"] as? Int ?? 0)
        stats.avgObjSizeBytes = map["avgObjSize"] as? Int ?? 0
        stats.totalIndexSizeBytes = Int64(map["totalIndexSize"] as? Int ?? 0)
        stats.indexCount = map["nindexes"] as? Int ?? 0

        if stats.storageSizeBytes > stats.sizeBytes {
            stats.wastedBytes = stats.storageSizeBytes - stats.sizeBytes
            stats.fragmentationRatio = Double(stats.wastedBytes) / Double(max(1, stats.storageSizeBytes))
        }
        return stats
    }

    func mongoCollectionMaintenance(
        container: String,
        database: String,
        collection: String,
        action: String,
        username: String,
        password: String,
        authDB: String
    ) async throws -> String {
        let dbName = Self.jsString(database)
        let colName = Self.jsString(collection)
        let act = action.lowercased()

        let js: String
        switch act {
        case "compact":
            js = """
            \(Self.mongoDumpJS)
            const d = db.getSiblingDB("\(dbName)");
            const res = d.runCommand({ compact: "\(colName)" });
            dump(res);
            """
        case "reindex":
            js = """
            \(Self.mongoDumpJS)
            const d = db.getSiblingDB("\(dbName)");
            const c = d.getCollection("\(colName)");
            const res = c.reIndex();
            dump(res);
            """
        case "validate":
            js = """
            \(Self.mongoDumpJS)
            const d = db.getSiblingDB("\(dbName)");
            const c = d.getCollection("\(colName)");
            const res = c.validate({ full: true });
            dump(res);
            """
        default:
            throw RemoteError.failed("Unknown maintenance action: \(action)")
        }

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB, timeout: 120)
        return Self.prettyJSON(obj)
    }

    func mongoFetchLogs(containerID: String, lines: Int = 100, filter: String = "") async throws -> [MongoLogItem] {
        let cid = containerID.replacingOccurrences(of: "'", with: "'\\''")
        let lim = max(10, min(lines, 500))
        let script = "docker logs --tail \(lim) '\(cid)' 2>&1"
        let out = try await exec(script, timeout: 15)

        var items: [MongoLogItem] = []
        for line in out.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("{") && trimmed.hasSuffix("}"),
               let data = trimmed.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let ts = (dict["t"] as? [String: Any])?["$date"] as? String ?? ""
                let sev = dict["s"] as? String ?? "I"
                let comp = dict["c"] as? String ?? "CONTROL"
                let msg = dict["msg"] as? String ?? ""
                items.append(MongoLogItem(
                    timestamp: ts,
                    severity: sev,
                    component: comp,
                    message: msg,
                    raw: trimmed
                ))
            } else {
                let parts = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
                let ts = parts.first ?? ""
                let sev = parts.count > 1 ? parts[1] : "I"
                let comp = parts.count > 2 ? parts[2] : ""
                let msg = parts.dropFirst(3).joined(separator: " ")
                items.append(MongoLogItem(
                    timestamp: ts,
                    severity: sev,
                    component: comp,
                    message: msg.isEmpty ? trimmed : msg,
                    raw: trimmed
                ))
            }
        }
        if !filter.isEmpty {
            let needle = filter.lowercased()
            return items.filter { $0.raw.lowercased().contains(needle) || $0.severity.lowercased() == needle }
        }
        return items
    }

    func mongoListUsers(
        container: String,
        username: String,
        password: String,
        authDB: String
    ) async throws -> [MongoUser] {
        let js = """
        \(Self.mongoDumpJS)
        let usersList = [];
        let authErr = null;
        try {
          let res = db.adminCommand({ usersInfo: { forAllDBs: true } });
          if (res && res.users) { usersList = res.users; }
        } catch(e1) {
          try {
            let res = db.getSiblingDB("admin").runCommand({ usersInfo: 1 });
            if (res && res.users) { usersList = res.users; }
          } catch(e2) {
            try {
              usersList = db.getSiblingDB("admin").getCollection("system.users").find({}).toArray();
            } catch(e3) {
              usersList = [];
              authErr = (e1 && (e1.errmsg || e1.message)) ? (e1.errmsg || e1.message) : String(e1);
            }
          }
        }

        let activeOps = [];
        try {
          let cur = db.adminCommand({ currentOp: 1, "$all": true });
          if (cur && cur.inprog) {
            activeOps = cur.inprog.map(function(op) {
              let eff = [];
              if (op.effectiveUsers && Array.isArray(op.effectiveUsers)) {
                eff = op.effectiveUsers.map(function(u) { return u.user || ""; });
              } else if (op.user) {
                eff = [String(op.user)];
              }
              return {
                opid: String(op.opid || Math.random()),
                client: String(op.client || op.client_s || ""),
                appName: String((op.appName || (op.clientMetadata && op.clientMetadata.application && op.clientMetadata.application.name)) || ""),
                active: Boolean(op.active),
                secs_running: Number(op.secs_running || 0),
                op: String(op.op || ""),
                ns: String(op.ns || ""),
                users: eff
              };
            });
          }
        } catch(e) {}

        dump({ users: usersList, inprog: activeOps, authError: authErr });
        """

        let obj = try await mongoEval(container: container, javascript: js, username: username, password: password, authDB: authDB)
        guard let map = obj as? [String: Any],
              let rawUsers = map["users"] as? [[String: Any]] else {
            return []
        }

        if rawUsers.isEmpty, let authErr = map["authError"] as? String, !authErr.isEmpty {
            let lower = authErr.lowercased()
            if lower.contains("requires authentication") || lower.contains("not authorized") || lower.contains("unauthorized") {
                throw RemoteError.failed(authErr)
            }
        }

        let rawInprog = map["inprog"] as? [[String: Any]] ?? []

        return rawUsers.compactMap { row in
            guard let userName = row["user"] as? String, !userName.isEmpty else { return nil }
            let userDB = row["db"] as? String ?? "admin"
            let rawRoles = row["roles"] as? [[String: Any]] ?? []
            let roles: [MongoUserRole] = rawRoles.compactMap { r in
                guard let role = r["role"] as? String else { return nil }
                let db = r["db"] as? String ?? userDB
                return MongoUserRole(role: role, db: db)
            }

            var customData: [String: String] = [:]
            if let cd = row["customData"] as? [String: Any] {
                for (k, v) in cd {
                    customData[k] = "\(v)"
                }
            }

            let matchingOps = rawInprog.filter { op in
                let opUsers = op["users"] as? [String] ?? []
                return opUsers.contains(userName)
            }

            let activeConns: [MongoActiveConnection] = matchingOps.map { op in
                MongoActiveConnection(
                    id: op["opid"] as? String ?? UUID().uuidString,
                    client: op["client"] as? String ?? "—",
                    appName: op["appName"] as? String ?? "—",
                    active: op["active"] as? Bool ?? false,
                    secsRunning: op["secs_running"] as? Double ?? 0,
                    currentOp: op["op"] as? String ?? "—",
                    ns: op["ns"] as? String ?? "—"
                )
            }

            return MongoUser(
                user: userName,
                db: userDB,
                roles: roles,
                customData: customData,
                activeConnections: activeConns
            )
        }.sorted { $0.user < $1.user }
    }

    func mongoCreateUser(
        container: String,
        user: String,
        userPassword: String,
        authDB: String,
        roles: [MongoUserRole],
        customData: [String: String],
        adminUser: String,
        adminPassword: String,
        adminAuthDB: String
    ) async throws {
        let uStr = Self.jsString(user)
        let pStr = Self.jsString(userPassword)
        let aDB = Self.jsString(authDB.isEmpty ? "admin" : authDB)

        let rolesDict = roles.map { ["role": $0.role, "db": $0.db] }
        let rolesData = (try? JSONSerialization.data(withJSONObject: rolesDict)) ?? Data("[]".utf8)
        let rolesJSON = String(decoding: rolesData, as: UTF8.self)

        let customDataObj = (try? JSONSerialization.data(withJSONObject: customData)) ?? Data("{}".utf8)
        let customJSON = String(decoding: customDataObj, as: UTF8.self)

        let js = """
        \(Self.mongoDumpJS)
        const target = db.getSiblingDB("\(aDB)");
        const res = target.createUser({
          user: "\(uStr)",
          pwd: "\(pStr)",
          roles: \(rolesJSON),
          customData: \(customJSON)
        });
        dump(res);
        """
        _ = try await mongoEval(container: container, javascript: js, username: adminUser, password: adminPassword, authDB: adminAuthDB)
    }

    func mongoUpdateUser(
        container: String,
        user: String,
        newPassword: String?,
        authDB: String,
        roles: [MongoUserRole],
        customData: [String: String],
        adminUser: String,
        adminPassword: String,
        adminAuthDB: String
    ) async throws {
        let uStr = Self.jsString(user)
        let aDB = Self.jsString(authDB.isEmpty ? "admin" : authDB)

        let rolesDict = roles.map { ["role": $0.role, "db": $0.db] }
        let rolesData = (try? JSONSerialization.data(withJSONObject: rolesDict)) ?? Data("[]".utf8)
        let rolesJSON = String(decoding: rolesData, as: UTF8.self)

        let customDataObj = (try? JSONSerialization.data(withJSONObject: customData)) ?? Data("{}".utf8)
        let customJSON = String(decoding: customDataObj, as: UTF8.self)

        var js = """
        \(Self.mongoDumpJS)
        const target = db.getSiblingDB("\(aDB)");
        """
        if let np = newPassword?.trimmingCharacters(in: .whitespacesAndNewlines), !np.isEmpty {
            let passStr = Self.jsString(np)
            js += "\ntarget.changeUserPassword(\"\(uStr)\", \"\(passStr)\");\n"
        }
        js += """
        const res = target.updateUser("\(uStr)", {
          roles: \(rolesJSON),
          customData: \(customJSON)
        });
        dump(res);
        """
        _ = try await mongoEval(container: container, javascript: js, username: adminUser, password: adminPassword, authDB: adminAuthDB)
    }

    func mongoDropUser(
        container: String,
        user: String,
        authDB: String,
        adminUser: String,
        adminPassword: String,
        adminAuthDB: String
    ) async throws {
        let uStr = Self.jsString(user)
        let aDB = Self.jsString(authDB.isEmpty ? "admin" : authDB)

        let js = """
        \(Self.mongoDumpJS)
        const target = db.getSiblingDB("\(aDB)");
        const res = target.dropUser("\(uStr)");
        dump(res);
        """
        _ = try await mongoEval(container: container, javascript: js, username: adminUser, password: adminPassword, authDB: adminAuthDB)
    }

    func fetchCronJobs() async throws -> [CronJob] {
        let script = "crontab -l 2>/dev/null || true"
        let out = try await exec(script, timeout: 15)
        var results: [CronJob] = []
        let lines = out.components(separatedBy: .newlines)

        var pendingComment = ""

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("#") {
                let contentAfterHash = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                if isCronScheduleLine(contentAfterHash) {
                    let (sched, cmd) = parseCronScheduleAndCommand(contentAfterHash)
                    results.append(CronJob(
                        id: UUID().uuidString,
                        schedule: sched,
                        command: cmd,
                        comment: pendingComment,
                        isEnabled: false,
                        rawLine: line,
                        isEnvVar: false
                    ))
                    pendingComment = ""
                } else {
                    if pendingComment.isEmpty {
                        pendingComment = contentAfterHash
                    } else {
                        pendingComment += "\n" + contentAfterHash
                    }
                }
                continue
            }

            if isEnvVarLine(trimmed) {
                results.append(CronJob(
                    id: UUID().uuidString,
                    schedule: "",
                    command: trimmed,
                    comment: pendingComment,
                    isEnabled: true,
                    rawLine: line,
                    isEnvVar: true
                ))
                pendingComment = ""
                continue
            }

            if isCronScheduleLine(trimmed) {
                let (sched, cmd) = parseCronScheduleAndCommand(trimmed)
                results.append(CronJob(
                    id: UUID().uuidString,
                    schedule: sched,
                    command: cmd,
                    comment: pendingComment,
                    isEnabled: true,
                    rawLine: line,
                    isEnvVar: false
                ))
                pendingComment = ""
            } else {
                results.append(CronJob(
                    id: UUID().uuidString,
                    schedule: "",
                    command: trimmed,
                    comment: pendingComment,
                    isEnabled: true,
                    rawLine: line,
                    isEnvVar: true
                ))
                pendingComment = ""
            }
        }
        return results
    }

    private func isEnvVarLine(_ line: String) -> Bool {
        guard let eqIdx = line.firstIndex(of: "=") else { return false }
        let varName = line[..<eqIdx].trimmingCharacters(in: .whitespaces)
        return !varName.contains(" ") && !varName.isEmpty && varName.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private func isCronScheduleLine(_ line: String) -> Bool {
        if line.hasPrefix("@reboot") || line.hasPrefix("@yearly") || line.hasPrefix("@annually") ||
           line.hasPrefix("@monthly") || line.hasPrefix("@weekly") || line.hasPrefix("@daily") ||
           line.hasPrefix("@midnight") || line.hasPrefix("@hourly") {
            return true
        }
        let parts = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        return parts.count >= 6
    }

    private func parseCronScheduleAndCommand(_ line: String) -> (schedule: String, command: String) {
        if line.hasPrefix("@") {
            let parts = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            let sched = parts.first ?? ""
            let cmd = parts.dropFirst().joined(separator: " ")
            return (sched, cmd)
        }
        let parts = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        if parts.count >= 6 {
            let sched = parts.prefix(5).joined(separator: " ")
            let cmd = parts.dropFirst(5).joined(separator: " ")
            return (sched, cmd)
        }
        return ("", line)
    }

    func saveCronJobs(_ jobs: [CronJob]) async throws {
        var lines: [String] = []
        for job in jobs {
            if !job.comment.isEmpty {
                let commentLines = job.comment.components(separatedBy: .newlines)
                for cl in commentLines {
                    lines.append("# \(cl)")
                }
            }
            if job.isEnvVar {
                lines.append(job.command)
            } else {
                if job.isEnabled {
                    lines.append("\(job.schedule) \(job.command)")
                } else {
                    lines.append("# \(job.schedule) \(job.command)")
                }
            }
        }
        let crontabText = lines.joined(separator: "\n") + "\n"
        let base64Str = Data(crontabText.utf8).base64EncodedString()
        let script = """
        tmpfile=$(mktemp /tmp/stt_cron.XXXXXX)
        echo '\(base64Str)' | base64 -d > "$tmpfile"
        crontab "$tmpfile"
        rm -f "$tmpfile"
        """
        _ = try await exec(script, timeout: 15)
    }

    func runCronJobNow(command: String) async throws -> (output: String, durationMs: Int, exitCode: Int) {
        let startTime = Date()
        let base64Cmd = Data(command.utf8).base64EncodedString()
        let script = """
        exec 2>&1
        CMD=$(echo '\(base64Cmd)' | base64 -d)
        eval "$CMD"
        echo "\n[STT_CRON_EXIT_CODE=$?]"
        """
        let out = try await exec(script, timeout: 60)
        let duration = Int(Date().timeIntervalSince(startTime) * 1000)

        var exitCode = 0
        var cleanOut = out
        if let range = out.range(of: "\n[STT_CRON_EXIT_CODE=") {
            let prefix = String(out[..<range.lowerBound])
            let suffix = String(out[range.upperBound...])
            if let endIdx = suffix.firstIndex(of: "]") {
                let codeStr = String(suffix[..<endIdx])
                exitCode = Int(codeStr) ?? 0
            }
            cleanOut = prefix
        } else if let range = out.range(of: "[STT_CRON_EXIT_CODE=") {
            let prefix = String(out[..<range.lowerBound])
            let suffix = String(out[range.upperBound...])
            if let endIdx = suffix.firstIndex(of: "]") {
                let codeStr = String(suffix[..<endIdx])
                exitCode = Int(codeStr) ?? 0
            }
            cleanOut = prefix
        }
        return (cleanOut.trimmingCharacters(in: .whitespacesAndNewlines), duration, exitCode)
    }

    func fetchCronLogs() async throws -> String {
        let script = """
        if command -v journalctl >/dev/null 2>&1; then
          out=$(journalctl -u cron -u crond --no-pager -n 250 2>/dev/null)
          if [ -n "$out" ]; then
            echo "$out"
            exit 0
          fi
        fi
        if [ -f /var/log/syslog ]; then
          grep -i CRON /var/log/syslog 2>/dev/null | tail -n 250 && exit 0
        fi
        if [ -f /var/log/cron ]; then
          tail -n 250 /var/log/cron 2>/dev/null && exit 0
        fi
        if [ -f /var/log/messages ]; then
          grep -i CRON /var/log/messages 2>/dev/null | tail -n 250 && exit 0
        fi
        echo "No standard cron log entries found in journalctl, /var/log/syslog, or /var/log/cron."
        """
        return try await exec(script, timeout: 15)
    }

    func fetchProjectScripts(path: String) async -> [ProjectScript] {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        cd '\(safe)' 2>/dev/null || exit 0
        if [ -f package.json ]; then
          node -e "try { const p = require('./package.json'); if (p.scripts) { Object.entries(p.scripts).forEach(([k, v]) => console.log('SCRIPT:' + k + ':::' + v)); } } catch(e){}" 2>/dev/null
        fi
        if [ -f Makefile ]; then
          grep -E '^[a-zA-Z0-9_-]+:' Makefile | cut -d: -f1 | while read -r t; do echo "SCRIPT:$t:::make $t"; done 2>/dev/null
        fi
        find . -maxdepth 2 -not -path '*/.*' -not -path './node_modules/*' -not -path './vendor/*' -not -path './venv/*' -not -path './.venv/*' -not -path './env/*' -name "*.sh" -type f 2>/dev/null | sort | while read -r f; do
          clean="${f#./}"
          echo "SCRIPT:$clean:::bash $clean"
        done
        """
        let res = await execAllowFail(script, timeout: 6)
        var scripts: [ProjectScript] = []
        for line in res.stdout.components(separatedBy: .newlines) {
            if line.hasPrefix("SCRIPT:") {
                let rest = line.dropFirst(7)
                let parts = rest.components(separatedBy: ":::")
                if parts.count >= 2 {
                    let name = parts[0].trimmingCharacters(in: .whitespaces)
                    let cmd = parts[1].trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty {
                        scripts.append(ProjectScript(name: name, command: cmd))
                    }
                }
            }
        }
        return scripts
    }

    func fetchProjectShellScripts(path: String) async -> [ProjectShellScript] {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        cd '\(safe)' 2>/dev/null || exit 0
        find . -maxdepth 3 -not -path '*/.*' -not -path './node_modules/*' -not -path './vendor/*' -not -path './venv/*' -not -path './.venv/*' -not -path './env/*' -name "*.sh" -type f 2>/dev/null | sort
        """
        let res = await execAllowFail(script, timeout: 6)
        var list: [ProjectShellScript] = []
        for line in res.stdout.components(separatedBy: .newlines) {
            var trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("./") {
                trimmed.removeFirst(2)
            }
            guard !trimmed.isEmpty else { continue }
            let name = (trimmed as NSString).lastPathComponent
            let normalizedPath = path.hasSuffix("/") ? String(path.dropLast()) : path
            let full = "\(normalizedPath)/\(trimmed)"
            list.append(ProjectShellScript(name: name, relativePath: trimmed, fullPath: full))
        }
        return list
    }


    func fetchGitCommits(path: String, limit: Int = 5) async -> [GitCommitItem] {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        cd '\(safe)' 2>/dev/null || exit 0
        git log -n \(limit) --pretty=format:"%H:::%an:::%cr:::%s" 2>/dev/null
        """
        let res = await execAllowFail(script, timeout: 5)
        var items: [GitCommitItem] = []
        for line in res.stdout.components(separatedBy: .newlines) {
            let parts = line.components(separatedBy: ":::")
            if parts.count >= 4 {
                items.append(GitCommitItem(
                    hash: parts[0],
                    author: parts[1],
                    dateString: parts[2],
                    message: parts[3]
                ))
            }
        }
        return items
    }

    func pingProjectHealth(url: String) async -> ProjectHealthResult {
        let safe = url.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        curl -s -o /dev/null -w "%{http_code} %{time_total}" '\(safe)' 2>/dev/null || echo "000 0"
        """
        let start = Date()
        let res = await execAllowFail(script, timeout: 8)
        let raw = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = raw.components(separatedBy: " ")
        let code = Int(parts.first ?? "0") ?? 0
        let timeSec = Double(parts.last ?? "0") ?? (Date().timeIntervalSince(start))
        let timeMs = Int(timeSec * 1000)
        let isUp = (200...399).contains(code)
        let text = code == 0 ? "Connection Refused / Offline" : "\(code) \(code == 200 ? "OK" : "")"
        return ProjectHealthResult(statusCode: code, responseTimeMs: timeMs, isUp: isUp, statusText: text)
    }

    func backupEnv(path: String) async -> (success: Bool, message: String) {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        cd '\(safe)' 2>/dev/null || exit 1
        if [ ! -f .env ]; then echo "NO_ENV"; exit 1; fi
        ts=$(date +%Y%m%d_%H%M%S)
        cp .env ".env.bak.$ts" && echo ".env.bak.$ts"
        """
        let res = await execAllowFail(script, timeout: 5)
        let text = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if res.status == 0 && text.contains(".env.bak.") {
            return (true, "Backed up to \(text)")
        } else if text == "NO_ENV" {
            return (false, "No .env file found to backup")
        } else {
            return (false, res.stderr.isEmpty ? "Backup failed" : res.stderr)
        }
    }

    func validateEnv(path: String) async -> (missingKeys: [String], extraKeys: [String]) {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        cd '\(safe)' 2>/dev/null || exit 1
        if [ -f .env.example ]; then cat .env.example; else echo "===NO_EXAMPLE==="; fi
        echo "===SPLIT==="
        if [ -f .env ]; then cat .env; else echo "===NO_ENV==="; fi
        """
        let res = await execAllowFail(script, timeout: 5)
        let parts = res.stdout.components(separatedBy: "===SPLIT===")
        guard parts.count == 2 else { return ([], []) }

        func parseKeys(_ src: String) -> Set<String> {
            var keys = Set<String>()
            for line in src.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                if let eq = trimmed.firstIndex(of: "=") {
                    let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
                    if !k.isEmpty { keys.insert(k) }
                }
            }
            return keys
        }

        let exampleKeys = parseKeys(parts[0])
        let envKeys = parseKeys(parts[1])

        let missing = Array(exampleKeys.subtracting(envKeys)).sorted()
        let extra = Array(envKeys.subtracting(exampleKeys)).sorted()
        return (missing, extra)
    }

    // MARK: - System Resource Cleaning (Temp, RAM, Swap, CPU)

    func cleanTemp() async throws -> (freedBytes: Int64, summary: String) {
        let script = #"""
        set +e
        b1=$(du -sk /tmp 2>/dev/null | awk '{print $1}' || echo 0)
        b2=$(du -sk /var/tmp 2>/dev/null | awk '{print $1}' || echo 0)
        b3=$(du -sk /var/cache/apt 2>/dev/null | awk '{print $1}' || echo 0)
        b_tot=$(( ${b1:-0} + ${b2:-0} + ${b3:-0} ))

        find /tmp -mindepth 1 -maxdepth 2 ! -name ".*" ! -type s ! -type p -atime +0 -delete 2>/dev/null || \
          sudo -n find /tmp -mindepth 1 -maxdepth 2 ! -name ".*" ! -type s ! -type p -atime +0 -delete 2>/dev/null || true

        find /var/tmp -mindepth 1 -maxdepth 2 ! -name ".*" ! -type s ! -type p -atime +1 -delete 2>/dev/null || \
          sudo -n find /var/tmp -mindepth 1 -maxdepth 2 ! -name ".*" ! -type s ! -type p -atime +1 -delete 2>/dev/null || true

        find /tmp -name "sctl-*" -delete 2>/dev/null || sudo -n find /tmp -name "sctl-*" -delete 2>/dev/null || true

        journalctl --vacuum-time=3d 2>/dev/null || sudo -n journalctl --vacuum-time=3d 2>/dev/null || true

        if command -v apt-get >/dev/null 2>&1; then
          apt-get clean 2>/dev/null || sudo -n apt-get clean 2>/dev/null || true
        elif command -v dnf >/dev/null 2>&1; then
          dnf clean all 2>/dev/null || sudo -n dnf clean all 2>/dev/null || true
        elif command -v yum >/dev/null 2>&1; then
          yum clean all 2>/dev/null || sudo -n yum clean all 2>/dev/null || true
        elif command -v pacman >/dev/null 2>&1; then
          pacman -Sc --noconfirm 2>/dev/null || sudo -n pacman -Sc --noconfirm 2>/dev/null || true
        fi

        rm -rf ~/.cache/thumbnails/* ~/.local/share/Trash/* 2>/dev/null || true

        a1=$(du -sk /tmp 2>/dev/null | awk '{print $1}' || echo 0)
        a2=$(du -sk /var/tmp 2>/dev/null | awk '{print $1}' || echo 0)
        a3=$(du -sk /var/cache/apt 2>/dev/null | awk '{print $1}' || echo 0)
        a_tot=$(( ${a1:-0} + ${a2:-0} + ${a3:-0} ))

        freed_kb=$(( b_tot > a_tot ? b_tot - a_tot : 0 ))
        freed_b=$(( freed_kb * 1024 ))
        printf "FREED_BYTES=%s\n" "$freed_b"
        """#
        let res = await execAllowFail(script, timeout: 25)
        var freedBytes: Int64 = 0
        for line in res.stdout.split(separator: "\n") {
            let str = String(line).trimmingCharacters(in: .whitespaces)
            if str.hasPrefix("FREED_BYTES=") {
                freedBytes = Int64(str.replacingOccurrences(of: "FREED_BYTES=", with: "")) ?? 0
            }
        }
        let summary = freedBytes > 0
            ? "Cleaned temporary files, package caches & journals. Freed \(Formatters.bytes(freedBytes))."
            : "Temporary files and system caches are already clean."
        return (freedBytes, summary)
    }

    func cleanRAM() async throws -> (freedBytes: Int64, summary: String) {
        let script = #"""
        set +e
        before_free=$(awk '/MemFree:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
        before_avail=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
        before_cached=$(awk '/Cached:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)

        sync 2>/dev/null || true

        if [ -w /proc/sys/vm/drop_caches ]; then
          echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true
        else
          sudo -n sh -c 'sync; echo 3 > /proc/sys/vm/drop_caches' 2>/dev/null || true
        fi

        if [ -w /proc/sys/vm/compact_memory ]; then
          echo 1 > /proc/sys/vm/compact_memory 2>/dev/null || true
        else
          sudo -n sh -c 'echo 1 > /proc/sys/vm/compact_memory' 2>/dev/null || true
        fi

        after_free=$(awk '/MemFree:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
        after_avail=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
        after_cached=$(awk '/Cached:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)

        freed_kb=0
        if [ "$after_avail" -gt 0 ] && [ "$before_avail" -gt 0 ] && [ "$after_avail" -gt "$before_avail" ]; then
          freed_kb=$(( after_avail - before_avail ))
        elif [ "$after_free" -gt "$before_free" ]; then
          freed_kb=$(( after_free - before_free ))
        elif [ "$before_cached" -gt "$after_cached" ]; then
          freed_kb=$(( before_cached - after_cached ))
        fi

        printf "FREED_BYTES=%s\n" "$(( freed_kb * 1024 ))"
        printf "BEFORE_CACHED_BYTES=%s\n" "$(( before_cached * 1024 ))"
        printf "AFTER_CACHED_BYTES=%s\n" "$(( after_cached * 1024 ))"
        """#
        let res = await execAllowFail(script, timeout: 20)
        var freedBytes: Int64 = 0
        for line in res.stdout.split(separator: "\n") {
            let str = String(line).trimmingCharacters(in: .whitespaces)
            if str.hasPrefix("FREED_BYTES=") {
                freedBytes = Int64(str.replacingOccurrences(of: "FREED_BYTES=", with: "")) ?? 0
            }
        }
        let summary = freedBytes > 0
            ? "Flushed page cache, dentries & inodes. Freed \(Formatters.bytes(freedBytes)) RAM."
            : "Filesystem buffers synced and caches dropped. Memory is optimized."
        return (freedBytes, summary)
    }

    func cleanSwap() async throws -> (freedBytes: Int64, summary: String) {
        let script = #"""
        set +e
        st=$(awk '/SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
        sf=$(awk '/SwapFree:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
        st_kb=${st:-0}
        sf_kb=${sf:-0}
        su_kb=$(( st_kb > sf_kb ? st_kb - sf_kb : 0 ))

        if [ "$st_kb" -eq 0 ]; then
          echo "STATUS=NO_SWAP"
          exit 0
        fi

        if [ "$su_kb" -eq 0 ]; then
          echo "STATUS=ALREADY_CLEAN"
          exit 0
        fi

        ma=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null || awk '/MemFree:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
        ma_kb=${ma:-0}

        needed_kb=$(( su_kb + 51200 ))
        if [ "$ma_kb" -lt "$needed_kb" ]; then
          echo "STATUS=LOW_RAM"
          echo "SWAP_USED_KB=$su_kb"
          echo "RAM_AVAIL_KB=$ma_kb"
          exit 0
        fi

        if [ $(id -u 2>/dev/null || echo 1000) -eq 0 ]; then
          swapoff -a && swapon -a
        else
          sudo -n swapoff -a && sudo -n swapon -a
        fi
        res=$?

        if [ $res -eq 0 ]; then
          echo "STATUS=OK"
          echo "FREED_BYTES=$(( su_kb * 1024 ))"
        else
          echo "STATUS=FAILED"
        fi
        """#
        let res = await execAllowFail(script, timeout: 35)
        var status = "UNKNOWN"
        var freedBytes: Int64 = 0
        var swapUsedKb: Int64 = 0
        var ramAvailKb: Int64 = 0

        for line in res.stdout.split(separator: "\n") {
            let str = String(line).trimmingCharacters(in: .whitespaces)
            if str.hasPrefix("STATUS=") {
                status = str.replacingOccurrences(of: "STATUS=", with: "")
            } else if str.hasPrefix("FREED_BYTES=") {
                freedBytes = Int64(str.replacingOccurrences(of: "FREED_BYTES=", with: "")) ?? 0
            } else if str.hasPrefix("SWAP_USED_KB=") {
                swapUsedKb = Int64(str.replacingOccurrences(of: "SWAP_USED_KB=", with: "")) ?? 0
            } else if str.hasPrefix("RAM_AVAIL_KB=") {
                ramAvailKb = Int64(str.replacingOccurrences(of: "RAM_AVAIL_KB=", with: "")) ?? 0
            }
        }

        switch status {
        case "NO_SWAP":
            return (0, "No swap space is configured on this server.")
        case "ALREADY_CLEAN":
            return (0, "Swap memory is already clean (0 B in use).")
        case "LOW_RAM":
            let swapUsedFormatted = Formatters.bytes(swapUsedKb * 1024)
            let ramAvailFormatted = Formatters.bytes(ramAvailKb * 1024)
            return (0, "Swap flush skipped: \(swapUsedFormatted) in swap exceeds safe RAM headroom (\(ramAvailFormatted) available).")
        case "OK":
            return (freedBytes, "Flushed and reset swap space. Freed \(Formatters.bytes(freedBytes)).")
        case "FAILED":
            throw RemoteError.failed("Failed to cycle swapoff/swapon. Root or sudo privileges are required.")
        default:
            return (freedBytes, "Swap check completed.")
        }
    }

    func cleanCPU() async throws -> (zombiesKilled: Int, summary: String) {
        let script = #"""
        set +e
        zombie_pids=$(ps -eo pid,stat 2>/dev/null | awk '$2 ~ /^Z/ {print $1}')
        zombie_count=0
        if [ -n "$zombie_pids" ]; then
          for zpid in $zombie_pids; do
            ppid=$(ps -o ppid= -p "$zpid" 2>/dev/null | tr -d ' ' || echo 1)
            kill -CHLD "$ppid" 2>/dev/null || sudo -n kill -CHLD "$ppid" 2>/dev/null || true
            sleep 0.05
            kill -9 "$zpid" 2>/dev/null || sudo -n kill -9 "$zpid" 2>/dev/null || true
            if [ "${ppid:-1}" -gt 1 ]; then
              pcomm=$(ps -o comm= -p "$ppid" 2>/dev/null | tr -d ' ')
              case "$pcomm" in
                systemd|init|sshd|dockerd|containerd|nginx|pm2|mongod|redis*|valkey*|node|bash|sh|zsh) ;;
                *)
                  kill -9 "$ppid" 2>/dev/null || sudo -n kill -9 "$ppid" 2>/dev/null || true
                  ;;
              esac
            fi
            zombie_count=$(( zombie_count + 1 ))
          done
        fi

        load1=$(awk '{print $1}' /proc/loadavg 2>/dev/null || echo "0.0")
        echo "ZOMBIES_REAPED=$zombie_count"
        echo "LOAD_1M=$load1"
        """#
        let res = await execAllowFail(script, timeout: 20)
        var zombies = 0
        var load1 = ""
        for line in res.stdout.split(separator: "\n") {
            let str = String(line).trimmingCharacters(in: .whitespaces)
            if str.hasPrefix("ZOMBIES_REAPED=") {
                zombies = Int(str.replacingOccurrences(of: "ZOMBIES_REAPED=", with: "")) ?? 0
            } else if str.hasPrefix("LOAD_1M=") {
                load1 = str.replacingOccurrences(of: "LOAD_1M=", with: "")
            }
        }
        let summary = zombies > 0
            ? "Reaped \(zombies) defunct/zombie process\(zombies == 1 ? "" : "es"). Process table cleaned (Load: \(load1))."
            : "No zombie or defunct processes detected. CPU process table is healthy (Load: \(load1))."
        return (zombies, summary)
    }

    func cleanAllSystemResources() async throws -> SystemCleanResult {
        var result = SystemCleanResult()
        var details: [String] = []

        // 1. Clean Temp
        do {
            let tempRes = try await cleanTemp()
            result.tempFreedBytes = tempRes.freedBytes
            details.append("Temp: \(tempRes.summary)")
        } catch {
            details.append("Temp: Failed to clean (\(error.localizedDescription))")
        }

        // 2. Clean RAM
        do {
            let ramRes = try await cleanRAM()
            result.ramFreedBytes = ramRes.freedBytes
            details.append("RAM: \(ramRes.summary)")
        } catch {
            details.append("RAM: Failed to clean caches (\(error.localizedDescription))")
        }

        // 3. Clean Swap
        do {
            let swapRes = try await cleanSwap()
            result.swapFreedBytes = swapRes.freedBytes
            details.append("Swap: \(swapRes.summary)")
        } catch {
            details.append("Swap: Skipped or failed (\(error.localizedDescription))")
        }

        // 4. Clean CPU
        do {
            let cpuRes = try await cleanCPU()
            result.zombiesReaped = cpuRes.zombiesKilled
            details.append("CPU: \(cpuRes.summary)")
        } catch {
            details.append("CPU: Could not reap processes (\(error.localizedDescription))")
        }

        result.details = details
        let totalFreedMem = result.ramFreedBytes + result.swapFreedBytes
        result.statusMessage = "Deep clean finished: \(Formatters.bytes(totalFreedMem)) memory freed, \(Formatters.bytes(result.tempFreedBytes)) temp cleaned, \(result.zombiesReaped) zombies reaped."
        result.isSuccess = true
        return result
    }

    // MARK: - Active User Sessions & Login Auditing

    func fetchActiveUserSessions() async throws -> [ActiveUserSession] {
        let script = #"""
        set +e
        if [ -f /usr/share/zoneinfo/Asia/Kolkata ]; then
            export TZ="Asia/Kolkata"
        else
            export TZ="IST-05:30"
        fi
        export PROCPS_USERLEN=64
        export PROCPS_FROMLEN=64

        # Track current SSH connection context
        MY_SSHD_PID="${PPID:-}"
        MY_SSHD_PARENT=""
        if [ -n "$MY_SSHD_PID" ] && [ "$MY_SSHD_PID" -gt 1 ] 2>/dev/null; then
            MY_SSHD_PARENT=$(ps -o ppid= -p "$MY_SSHD_PID" 2>/dev/null | tr -d ' ' || echo "")
        fi
        MY_SSH_TTY=$(tty 2>/dev/null | sed 's|/dev/||' || echo "")

        used_pids=""

        if command -v w >/dev/null 2>&1; then
            w -h 2>/dev/null | awk '
            function is_tty(v) {
                if (v ~ /\./ || v ~ /:/ || v ~ /^[0-9]{1,3}\.[0-9]{1,3}/) return 0;
                if (v ~ /^(pts\/|tty|console|vc\/|pty\/)/) return 1;
                return 0;
            }
            {
                u = $1
                if (is_tty($2)) {
                    t = $2
                    f = $3
                    l = $4
                    idl = $5
                    cmd_start = 8
                } else {
                    t = "notty"
                    f = $2
                    l = $3
                    idl = $4
                    cmd_start = 7
                }
                if (f == "" || f == "-") f = "local"
                cmd = ""
                for (i = cmd_start; i <= NF; i++) {
                    cmd = (cmd == "") ? $i : cmd " " $i
                }
                if (cmd == "") cmd = "shell"
                sub(/^\/dev\//, "", t)

                # Recover full username if w truncated it
                if (cmd ~ /^sshd:[ ]*[^ ]+/) {
                    split(cmd, cp, /[ :@]+/)
                    if (cp[2] != "" && cp[2] != "[priv]" && cp[2] != "[net]" && length(cp[2]) > length(u)) {
                        u = cp[2]
                    }
                }
                print u "|" t "|" f "|" l "|" idl "|" cmd
            }
            ' | while IFS='|' read -r u t f l idl cmd; do
                [ -z "$u" ] && continue

                # Locate PID for this session
                p=""
                if [ "$t" != "notty" ] && [ -n "$t" ]; then
                    p=$(ps -t "$t" -o pid= 2>/dev/null | head -n 1 | tr -d ' ')
                    [ -z "$p" ] && p=$(pgrep -t "$t" 2>/dev/null | head -n 1 | tr -d ' ')
                fi
                if [ -z "$p" ]; then
                    for cand in $(ps -eo pid,args 2>/dev/null | grep -E "sshd:.*$u" | grep -v grep | awk '{print $1}'); do
                        case " $used_pids " in
                            *" $cand "*) ;;
                            *) p="$cand"; used_pids="$used_pids $cand"; break ;;
                        esac
                    done
                fi

                # Query loginctl session ID if systemd is present
                sid=""
                if command -v loginctl >/dev/null 2>&1; then
                    if [ -n "$p" ]; then
                        sid=$(loginctl session-status "$p" 2>/dev/null | head -n 1 | awk '{print $1}')
                    fi
                    if [ -z "$sid" ] && [ "$t" != "notty" ] && [ -n "$t" ]; then
                        sid=$(loginctl list-sessions --no-legend 2>/dev/null | awk -v t="$t" '$NF == t {print $1; exit}')
                    fi
                fi

                # Determine if this row corresponds to the current app SSH connection
                is_curr="0"
                if [ -n "$p" ]; then
                    if [ "$p" = "$MY_SSHD_PID" ] || [ "$p" = "$MY_SSHD_PARENT" ]; then
                        is_curr="1"
                    fi
                fi
                if [ "$is_curr" = "0" ] && [ -n "$MY_SSH_TTY" ] && [ "$t" = "$MY_SSH_TTY" ] && [ "$t" != "notty" ]; then
                    is_curr="1"
                fi

                # Extract accurate login time in IST
                if [ -n "$p" ]; then
                    ps_time=$(ps -p "$p" -o lstart= 2>/dev/null | awk '{if(NF>=5) printf "%s %s %s IST", $3, $2, substr($4,1,5)}')
                    if [ -n "$ps_time" ]; then
                        l="$ps_time"
                    fi
                fi
                case "$l" in
                    *IST*) ;;
                    *) l="$l IST" ;;
                esac

                echo "$u|$t|$f|$l|$idl|$p|$cmd|$is_curr|$sid"
            done
        else
            who -u 2>/dev/null || who 2>/dev/null | while IFS= read -r line; do
                [ -z "$line" ] && continue
                u=$(echo "$line" | awk '{print $1}')
                t=$(echo "$line" | awk '{print $2}' | sed 's|/dev/||')

                f=$(echo "$line" | grep -o '([^)]*)' | tr -d '()' | head -n 1)
                [ -z "$f" ] && f="local"

                l=$(echo "$line" | awk '{for(i=3;i<=NF;i++) if($i ~ /^[0-9]{2}:[0-9]{2}/) {print $(i-1)" "$i; exit}}')
                [ -z "$l" ] && l=$(echo "$line" | awk '{print $3" "$4}')

                p=$(echo "$line" | awk '{for(i=3;i<=NF;i++) if($i ~ /^[0-9]+$/ && length($i)>=2) {print $i; exit}}')

                idl=$(echo "$line" | awk '{for(i=3;i<=NF;i++) if($i == "." || $i ~ /^[0-9]+:[0-9]+/ || $i == "old") {print $i; exit}}')
                [ -z "$idl" ] && idl="."

                cmd="shell"
                if [ -n "$t" ]; then
                    cmd_proc=$(ps -t "$t" -o args= 2>/dev/null | tail -n 1)
                    [ -n "$cmd_proc" ] && cmd="$cmd_proc"
                fi

                sid=""
                is_curr="0"
                if [ -n "$p" ] && [ "$p" = "$MY_SSHD_PID" -o "$p" = "$MY_SSHD_PARENT" ]; then
                    is_curr="1"
                fi

                if [ -n "$p" ]; then
                    ps_time=$(ps -p "$p" -o lstart= 2>/dev/null | awk '{if(NF>=5) printf "%s %s %s IST", $3, $2, substr($4,1,5)}')
                    if [ -n "$ps_time" ]; then
                        l="$ps_time"
                    fi
                fi
                case "$l" in
                    *IST*) ;;
                    *) l="$l IST" ;;
                esac

                echo "$u|$t|$f|$l|$idl|$p|$cmd|$is_curr|$sid"
            done
        fi
        """#

        let raw = try await exec(script, timeout: 10)
        let lines = raw.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var list: [ActiveUserSession] = []

        for line in lines {
            let p = line.components(separatedBy: "|")
            guard p.count >= 7 else { continue }
            let user = p[0].trimmingCharacters(in: .whitespaces)
            let tty = p[1].trimmingCharacters(in: .whitespaces)
            let fromHost = p[2].trimmingCharacters(in: .whitespaces)
            let loginTime = p[3].trimmingCharacters(in: .whitespaces)
            let idleTime = p[4].trimmingCharacters(in: .whitespaces)
            let pid = p[5].trimmingCharacters(in: .whitespaces)
            let what = p[6].trimmingCharacters(in: .whitespaces)
            let isCurrent = p.count > 7 ? (p[7].trimmingCharacters(in: .whitespaces) == "1") : false
            let sessionId = p.count > 8 ? p[8].trimmingCharacters(in: .whitespaces) : ""

            guard !user.isEmpty && !tty.isEmpty else { continue }

            list.append(ActiveUserSession(
                user: user,
                tty: tty,
                fromHost: fromHost,
                loginTime: loginTime,
                idleTime: idleTime,
                what: what,
                pid: pid,
                isCurrentAppSession: isCurrent,
                sessionId: sessionId
            ))
        }
        return list
    }

    func fetchLoginAuditHistory(limit: Int = 30) async throws -> [LoginAuditEntry] {
        let script = #"""
        if [ -f /usr/share/zoneinfo/Asia/Kolkata ]; then
            export TZ="Asia/Kolkata"
        else
            export TZ="IST-05:30"
        fi
        last -n \#(limit) 2>/dev/null || true
        """#
        let raw = try await exec(script, timeout: 8)
        let lines = raw.components(separatedBy: "\n").filter {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.contains("wtmp begins")
        }

        var results: [LoginAuditEntry] = []
        for line in lines {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 4 else { continue }

            let user = parts[0]
            let tty = parts[1]
            let fromHost: String
            let loginTime: String
            let logoutTime: String
            let duration: String

            if user.lowercased() == "reboot" {
                fromHost = "kernel"
                let rawTime = parts.dropFirst(2).prefix(4).joined(separator: " ")
                loginTime = rawTime.contains("IST") ? rawTime : "\(rawTime) IST"
                logoutTime = line.lowercased().contains("still running") ? "still running" : "reboot"
                duration = ""
            } else {
                fromHost = parts[2].hasPrefix(":") || parts[2].contains(".") || parts[2].contains("tmux") ? parts[2] : "local"
                let remaining = line.lowercased()
                if remaining.contains("still logged in") {
                    logoutTime = "still logged in"
                    let rawTime = parts.dropFirst(fromHost == "local" ? 2 : 3).prefix(4).joined(separator: " ")
                    loginTime = rawTime.contains("IST") ? rawTime : "\(rawTime) IST"
                    duration = "Active"
                } else if let dashIdx = parts.firstIndex(of: "-") {
                    let beforeDash = parts.prefix(upTo: dashIdx)
                    let rawTime = beforeDash.suffix(4).joined(separator: " ")
                    loginTime = rawTime.contains("IST") ? rawTime : "\(rawTime) IST"
                    let rawLogout = parts.count > dashIdx + 1 ? parts[dashIdx + 1] : "logged out"
                    logoutTime = (rawLogout.contains(":") && !rawLogout.contains("IST")) ? "\(rawLogout) IST" : rawLogout
                    duration = parts.last?.hasPrefix("(") == true ? parts.last ?? "" : ""
                } else {
                    let rawTime = parts.dropFirst(2).prefix(4).joined(separator: " ")
                    loginTime = rawTime.contains("IST") ? rawTime : "\(rawTime) IST"
                    logoutTime = "closed"
                    duration = ""
                }
            }

            results.append(LoginAuditEntry(
                user: user,
                tty: tty,
                fromHost: fromHost,
                loginTime: loginTime,
                logoutTime: logoutTime,
                duration: duration
            ))
        }
        return results
    }

    func fetchFailedLogins(limit: Int = 20) async throws -> [FailedLoginEntry] {
        let script = #"""
        set +e
        if [ -f /usr/share/zoneinfo/Asia/Kolkata ]; then
            export TZ="Asia/Kolkata"
        else
            export TZ="IST-05:30"
        fi
        if command -v lastb >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
            sudo -n TZ="$TZ" lastb -n \#(limit) 2>/dev/null | head -n \#(limit)
        elif [ -r /var/log/auth.log ]; then
            grep -E 'Failed password|authentication failure' /var/log/auth.log 2>/dev/null | tail -n \#(limit)
        elif [ -r /var/log/secure ]; then
            grep -E 'Failed password|authentication failure' /var/log/secure 2>/dev/null | tail -n \#(limit)
        elif sudo -n true 2>/dev/null; then
            sudo -n grep -E 'Failed password|authentication failure' /var/log/auth.log /var/log/secure 2>/dev/null | tail -n \#(limit)
        fi
        """#

        let raw = (try? await exec(script, timeout: 8)) ?? ""
        let lines = raw.components(separatedBy: "\n").filter {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.contains("btmp begins")
        }

        var results: [FailedLoginEntry] = []
        for line in lines {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard !parts.isEmpty else { continue }
            let user = parts[0]
            let source = parts.count > 2 ? parts[2] : "unknown"
            let rawTime = parts.count > 5 ? parts.suffix(parts.count - 3).prefix(4).joined(separator: " ") : ""
            let istTime = rawTime.isEmpty ? "Recent" : (rawTime.contains("IST") ? rawTime : "\(rawTime) IST")
            results.append(FailedLoginEntry(
                user: user,
                source: source,
                timestamp: istTime,
                message: line
            ))
        }
        return results
    }

    func terminateUserSession(
        tty: String,
        pid: String? = nil,
        user: String? = nil,
        sessionId: String? = nil
    ) async throws -> String {
        let safeTty = tty.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "/dev/", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let safePid = (pid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let safeUser = (user ?? "").replacingOccurrences(of: "'", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let safeSid = (sessionId ?? "").replacingOccurrences(of: "'", with: "").trimmingCharacters(in: .whitespacesAndNewlines)

        let script = #"""
        set +e
        out=""

        # 1. Terminate systemd session if available
        if [ -n "\#(safeSid)" ] && command -v loginctl >/dev/null 2>&1; then
            loginctl terminate-session "\#(safeSid)" 2>/dev/null || sudo -n loginctl terminate-session "\#(safeSid)" 2>/dev/null || true
            loginctl kill-session "\#(safeSid)" 2>/dev/null || sudo -n loginctl kill-session "\#(safeSid)" 2>/dev/null || true
            out="Terminated systemd session \#(safeSid)"
        fi

        # 2. Terminate by PID
        if [ -n "\#(safePid)" ] && [ "\#(safePid)" -gt 1 ] 2>/dev/null; then
            pkill -TERM -P "\#(safePid)" 2>/dev/null || sudo -n pkill -TERM -P "\#(safePid)" 2>/dev/null || true
            pkill -9 -P "\#(safePid)" 2>/dev/null || sudo -n pkill -9 -P "\#(safePid)" 2>/dev/null || true
            kill -TERM "\#(safePid)" 2>/dev/null || sudo -n kill -TERM "\#(safePid)" 2>/dev/null || true
            kill -9 "\#(safePid)" 2>/dev/null || sudo -n kill -9 "\#(safePid)" 2>/dev/null || true
            out="${out:+$out, }Killed PID \#(safePid)"
        fi

        # 3. Terminate by TTY if real terminal device
        if [ -n "\#(safeTty)" ] && [ "\#(safeTty)" != "notty" ] && [ "\#(safeTty)" != "local" ] && [ "\#(safeTty)" != "-" ]; then
            pkill -9 -t "\#(safeTty)" 2>/dev/null || sudo -n pkill -9 -t "\#(safeTty)" 2>/dev/null || true
            fuser -k -9 "/dev/\#(safeTty)" 2>/dev/null || sudo -n fuser -k -9 "/dev/\#(safeTty)" 2>/dev/null || true
            out="${out:+$out, }Killed TTY \#(safeTty)"
        fi

        # 4. If this was an sshd notty process for this user, also terminate parent monitor process if present
        if [ -n "\#(safePid)" ] && [ "\#(safeTty)" = "notty" ]; then
            ppid=$(ps -o ppid= -p "\#(safePid)" 2>/dev/null | tr -d ' ')
            if [ -n "$ppid" ] && [ "$ppid" -gt 1 ] 2>/dev/null; then
                pargs=$(ps -o args= -p "$ppid" 2>/dev/null)
                if echo "$pargs" | grep -qE "sshd:.*(\#(safeUser)|priv)"; then
                    kill -9 "$ppid" 2>/dev/null || sudo -n kill -9 "$ppid" 2>/dev/null || true
                    out="${out:+$out, }Killed parent monitor $ppid"
                fi
            fi
        fi

        echo "${out:-Session termination signal sent}"
        """#

        let res = await execAllowFail(script, timeout: 12)
        let trimmed = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (res.stderr.isEmpty ? "Termination signal dispatched" : res.stderr) : trimmed
    }

    func broadcastWallMessage(_ message: String) async throws -> String {
        let clean = message.replacingOccurrences(of: "'", with: "'\\''")
        let script = "printf '%s\\n' '\(clean)' | wall 2>&1 || sudo -n wall '\(clean)' 2>&1"
        let res = await execAllowFail(script, timeout: 8)
        return res.stdout.isEmpty ? "Broadcast sent" : res.stdout
    }

    // MARK: - Advanced Valkey & Redis Operations

    func hasRunningValkey() async -> Bool {
        let result = await execAllowFail("docker ps --format '{{.Image}} {{.Names}}'", timeout: 12)
        if result.status == 0 {
            for line in result.stdout.split(separator: "\n") {
                let hay = line.lowercased()
                if (hay.contains("valkey") || hay.contains("redis")) && !hay.contains("commander") && !hay.contains("insight") && !hay.contains("exporter") {
                    return true
                }
            }
        }
        let hostCheck = await execAllowFail("pgrep -i valkey >/dev/null || pgrep -i redis >/dev/null || ss -tulpn 2>/dev/null | grep -q ':6379 ' && echo 1 || echo 0", timeout: 8)
        return hostCheck.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }

    func fetchValkeyInstances() async throws -> [ValkeyInstance] {
        var instances: [ValkeyInstance] = []
        let containers = (try? await fetchDocker()) ?? []
        for c in containers where c.isValkey && c.status == "running" {
            let env = await inspectContainerEnv(id: c.id)
            var pass = parseRedisPassword(from: env["VALKEY_URL"] ?? "")
            if pass.isEmpty { pass = parseRedisPassword(from: env["REDIS_URL"] ?? "") }
            if pass.isEmpty { pass = parseRedisPassword(from: env["REDIS_CACHE_URL"] ?? "") }
            if pass.isEmpty { pass = parseRedisPassword(from: env["CACHE_URL"] ?? "") }
            if pass.isEmpty {
                pass = env["VALKEY_PASSWORD"]
                    ?? env["REDIS_PASSWORD"]
                    ?? env["VALKEY_AUTH"]
                    ?? env["REDIS_AUTH"]
                    ?? env["REQUIREPASS"]
                    ?? env["REDIS_PASS"]
                    ?? env["VALKEY_PASS"]
                    ?? env["REDISCLI_AUTH"]
                    ?? env["VALKEYCLI_AUTH"]
                    ?? ""
            }
            if pass.isEmpty {
                // Also inspect container args/entrypoint/cmd for --requirepass
                let inspectRaw = await execAllowFail("docker inspect --format '{{json .Config.Cmd}} {{json .Config.Entrypoint}} {{json .Args}}' '\(c.id)' 2>/dev/null", timeout: 6)
                if inspectRaw.status == 0 && inspectRaw.stdout.contains("--requirepass") {
                    let parts = inspectRaw.stdout.components(separatedBy: "--requirepass")
                    if parts.count > 1 {
                        let after = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                        let token = after.split(separator: "\"").first.map(String.init) ?? after.split(separator: " ").first.map(String.init) ?? ""
                        pass = token.trimmingCharacters(in: CharacterSet(charactersIn: "[]\",' "))
                    }
                }
            }
            if pass.isEmpty {
                let wd = c.labels["com.docker.compose.project.working_dir"] ?? c.projectPath ?? ""
                if !wd.isEmpty {
                    let safeWd = wd.replacingOccurrences(of: "'", with: "'\\''")
                    let res = await execAllowFail("cat '\(safeWd)/.env' 2>/dev/null", timeout: 4)
                    if res.status == 0 && !res.stdout.isEmpty {
                        var envMap: [String: String] = [:]
                        for line in res.stdout.split(separator: "\n") {
                            let trimmed = line.trimmingCharacters(in: .whitespaces)
                            if trimmed.hasPrefix("#") { continue }
                            let parts = trimmed.split(separator: "=", maxSplits: 1)
                            if parts.count == 2 {
                                let k = String(parts[0]).trimmingCharacters(in: .whitespaces)
                                let v = String(parts[1]).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                                envMap[k] = v
                            }
                        }
                        var foundPass = parseRedisPassword(from: envMap["VALKEY_URL"] ?? "")
                        if foundPass.isEmpty { foundPass = parseRedisPassword(from: envMap["REDIS_URL"] ?? "") }
                        if foundPass.isEmpty { foundPass = parseRedisPassword(from: envMap["REDIS_CACHE_URL"] ?? "") }
                        if foundPass.isEmpty { foundPass = parseRedisPassword(from: envMap["CACHE_URL"] ?? "") }
                        if foundPass.isEmpty {
                            foundPass = envMap["VALKEY_PASSWORD"]
                                ?? envMap["REDIS_PASSWORD"]
                                ?? envMap["VALKEY_AUTH"]
                                ?? envMap["REDIS_AUTH"]
                                ?? envMap["REQUIREPASS"]
                                ?? envMap["REDIS_PASS"]
                                ?? envMap["VALKEY_PASS"]
                                ?? envMap["REDISCLI_AUTH"]
                                ?? envMap["VALKEYCLI_AUTH"]
                                ?? ""
                        }
                        pass = foundPass
                    }
                }
            }
            if pass.isEmpty {
                let confCmd = "docker exec -i '\(c.id)' sh -c 'grep -h -E \"^\\\\s*(requirepass|masterauth)\\\\s+\" /etc/redis/redis.conf /etc/redis/*.conf /etc/valkey/valkey.conf /etc/valkey/*.conf /etc/redis.conf /etc/valkey.conf /usr/local/etc/redis/redis.conf 2>/dev/null' 2>/dev/null | head -n 1 | awk '{print $2}' | tr -d '\"\\r\\n'"
                let confRes = await execAllowFail(confCmd, timeout: 5)
                let foundPass = confRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if !foundPass.isEmpty {
                    pass = foundPass
                }
            }
            instances.append(ValkeyInstance(
                id: c.id,
                name: c.name,
                image: c.image,
                status: c.status,
                ports: c.ports,
                password: parseRedisPassword(from: pass),
                isDocker: true
            ))
        }

        let hostCheck = await execAllowFail("pgrep -i valkey >/dev/null || pgrep -i redis >/dev/null || ss -tulpn 2>/dev/null | grep -q ':6379 ' && echo 1 || echo 0", timeout: 8)
        if hostCheck.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "1" {
            // Auto-discover host requirepass / masterauth from configuration files
            let hostPassCmd = """
            grep -h -E "^\\s*(requirepass|masterauth)\\s+" /etc/redis/redis.conf /etc/redis/*.conf /etc/valkey/valkey.conf /etc/valkey/*.conf /etc/redis.conf /etc/valkey.conf /usr/local/etc/redis/redis.conf /etc/redis/redis-server.conf 2>/dev/null | head -n 1 | awk '{print $2}' | tr -d '"\\r\\n'
            """
            let hostPassRes = await execAllowFail(hostPassCmd, timeout: 6)
            var hostPass = hostPassRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

            if hostPass.isEmpty {
                // Also check environment and compose .env on host
                let hostEnvCmd = """
                grep -h -E "(VALKEY_URL|REDIS_URL|VALKEY_PASSWORD|REDIS_PASSWORD|REDIS_AUTH|VALKEY_AUTH|REQUIREPASS)=" /etc/environment ~/.env /var/www/*/.env /home/*/.env 2>/dev/null | head -n 5
                """
                let hostEnvRes = await execAllowFail(hostEnvCmd, timeout: 4)
                let rawEnv = hostEnvRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawEnv.isEmpty {
                    for line in rawEnv.split(separator: "\n") {
                        let parsed = parseRedisPassword(from: String(line))
                        if !parsed.isEmpty {
                            hostPass = parsed
                            break
                        }
                    }
                }
            }

            instances.append(ValkeyInstance(
                id: "host-service",
                name: "Host Valkey / Redis",
                image: "native service",
                status: "running",
                ports: ["6379"],
                password: parseRedisPassword(from: hostPass),
                isDocker: false
            ))
        }
        return instances
    }

    private func valkeyScriptHeader(pass: String) -> String {
        let cleanPass = parseRedisPassword(from: pass)
        let safePass = cleanPass.replacingOccurrences(of: "'", with: "'\\''")
        return """
        set +e
        export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:/snap/bin:$PATH"
        CLI=$(command -v valkey-cli || command -v redis-cli || which valkey-cli || which redis-cli || ls /usr/bin/valkey-cli /usr/bin/redis-cli /usr/local/bin/valkey-cli /usr/local/bin/redis-cli /snap/bin/redis-cli 2>/dev/null | head -n 1)
        if [ -z "$CLI" ]; then echo "ERR=No valkey-cli or redis-cli found"; exit 1; fi
        PASS='\(safePass)'
        if [ -n "$PASS" ]; then
            export REDISCLI_AUTH="$PASS"
            export VALKEYCLI_AUTH="$PASS"
            if "$CLI" --no-auth-warning -a "$PASS" ping >/dev/null 2>&1; then
                EXEC_CLI() { "$CLI" --no-auth-warning -a "$PASS" "$@"; }
            elif "$CLI" ping >/dev/null 2>&1; then
                EXEC_CLI() { "$CLI" "$@"; }
            elif "$CLI" -a "$PASS" ping >/dev/null 2>&1; then
                EXEC_CLI() { "$CLI" -a "$PASS" "$@"; }
            elif "$CLI" --user default -a "$PASS" ping >/dev/null 2>&1; then
                EXEC_CLI() { "$CLI" --user default -a "$PASS" "$@"; }
            else
                EXEC_CLI() { "$CLI" -a "$PASS" "$@"; }
            fi
        else
            EXEC_CLI() { "$CLI" "$@"; }
        fi
        """
    }

    private func valkeyExecScript(instance: ValkeyInstance, scriptContent: String, timeout: TimeInterval = 30) async throws -> String {
        let b64 = Data(scriptContent.utf8).base64EncodedString()
        let runner: String
        if instance.isDocker {
            let cid = instance.id.replacingOccurrences(of: "'", with: "'\\''")
            runner = "echo '\(b64)' | base64 -d | docker exec -i '\(cid)' sh"
        } else {
            runner = "echo '\(b64)' | base64 -d | sh"
        }
        let res = await execAllowFail(runner, timeout: timeout)
        let combined = (res.stdout + "\n" + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        if combined.contains("NOAUTH") || combined.contains("ERR=NOAUTH") || combined.localizedCaseInsensitiveContains("authentication required") {
            let pass = instance.password.trimmingCharacters(in: .whitespacesAndNewlines)
            if pass.isEmpty {
                throw RemoteError.failed("Authentication required. Please enter password in toolbar.")
            } else {
                throw RemoteError.failed("Authentication failed: Valkey/Redis rejected the provided password. Please check your password in the toolbar.")
            }
        }
        if combined.contains("WRONGPASS") || combined.contains("ERR=WRONGPASS") || combined.localizedCaseInsensitiveContains("invalid username-password") {
            throw RemoteError.failed("Authentication failed: Invalid password for Valkey/Redis instance. Please check your password in the toolbar.")
        }
        if res.status != 0 && !res.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && res.stdout.isEmpty {
            throw RemoteError.failed(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return res.stdout
    }

    func valkeyGetServerInfo(instance: ValkeyInstance) async throws -> ValkeyServerInfo {
        let header = valkeyScriptHeader(pass: instance.password)
        let script = """
        \(header)
        RAW_INFO=$(EXEC_CLI --raw info 2>&1)
        if echo "$RAW_INFO" | grep -qi "NOAUTH"; then echo "ERR=NOAUTH"; exit 1; fi
        if echo "$RAW_INFO" | grep -qi "WRONGPASS"; then echo "ERR=WRONGPASS"; exit 1; fi
        echo "$RAW_INFO"
        """
        let raw = try await valkeyExecScript(instance: instance, scriptContent: script, timeout: 15)
        var info = ValkeyServerInfo()
        var currentSection = "General"
        var sectionDict: [String: [ValkeyInfoEntry]] = [:]

        for line in raw.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#") {
                currentSection = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                continue
            }
            if let colonIdx = trimmed.firstIndex(of: ":") {
                let key = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let val = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                var list = sectionDict[currentSection] ?? []
                list.append(ValkeyInfoEntry(key: key, value: val))
                sectionDict[currentSection] = list

                switch key {
                case "valkey_version":
                    info.version = "Valkey \(val)"
                case "redis_version":
                    if info.version.isEmpty { info.version = "Redis \(val)" }
                case "redis_mode":
                    info.serverMode = val
                case "os":
                    info.os = val
                case "uptime_in_days":
                    info.uptimeDays = Int(val) ?? 0
                case "connected_clients":
                    info.connectedClients = Int(val) ?? 0
                case "blocked_clients":
                    info.blockedClients = Int(val) ?? 0
                case "used_memory_human":
                    info.usedMemoryHuman = val
                case "used_memory_peak_human":
                    info.peakMemoryHuman = val
                case "mem_fragmentation_ratio":
                    info.memFragmentationRatio = val
                case "total_commands_processed":
                    info.totalCommands = Int64(val) ?? 0
                case "instantaneous_ops_per_sec":
                    info.opsPerSec = Int(val) ?? 0
                case "role":
                    info.role = val
                case "connected_slaves":
                    info.connectedSlaves = Int(val) ?? 0
                default:
                    break
                }
            }
        }
        info.rawSections = sectionDict

        var hits: Double = 0
        var misses: Double = 0
        for (_, list) in sectionDict {
            for item in list {
                if item.key == "keyspace_hits" { hits = Double(item.value) ?? 0 }
                if item.key == "keyspace_misses" { misses = Double(item.value) ?? 0 }
            }
        }
        if hits + misses > 0 {
            info.hitRatePercentage = (hits / (hits + misses)) * 100.0
        }

        if let keyspace = sectionDict["Keyspace"] {
            var sum = 0
            for item in keyspace {
                for part in item.value.split(separator: ",") {
                    if part.hasPrefix("keys=") {
                        let num = String(part.dropFirst(5))
                        sum += Int(num) ?? 0
                    }
                }
            }
            info.totalKeys = sum
        }

        return info
    }

    func valkeyListDatabases(instance: ValkeyInstance) async throws -> [ValkeyDBInfo] {
        let header = valkeyScriptHeader(pass: instance.password)
        let script = """
        \(header)
        KEYSPACE_OUT=$(EXEC_CLI --raw info keyspace 2>&1 | grep -v -i "warning: using a password" | tr -d '\\r')
        if echo "$KEYSPACE_OUT" | grep -qi "NOAUTH"; then echo "ERR=NOAUTH"; exit 1; fi
        if echo "$KEYSPACE_OUT" | grep -qi "WRONGPASS"; then echo "ERR=WRONGPASS"; exit 1; fi
        echo "$KEYSPACE_OUT"
        DB0_SIZE=$(EXEC_CLI --raw -n 0 DBSIZE 2>/dev/null | grep -v -i "warning: using a password" | tr -d '\\r\\n')
        echo "DB0_SIZE|$DB0_SIZE"
        """
        let raw = try await valkeyExecScript(instance: instance, scriptContent: script, timeout: 12)
        var dbMap: [Int: (keys: Int, expires: Int, ttl: Int)] = [:]
        for line in raw.split(separator: "\n") {
            let str = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            if str.hasPrefix("db") && str.contains(":") {
                let parts = str.split(separator: ":", maxSplits: 1)
                let dbNumStr = parts[0].dropFirst(2)
                if let dbIdx = Int(dbNumStr) {
                    var k = 0
                    var exp = 0
                    var ttl = 0
                    if parts.count > 1 {
                        let subparts = parts[1].split(separator: ",")
                        for sub in subparts {
                            if sub.hasPrefix("keys=") { k = Int(sub.dropFirst(5)) ?? 0 }
                            else if sub.hasPrefix("expires=") { exp = Int(sub.dropFirst(8)) ?? 0 }
                            else if sub.hasPrefix("avg_ttl=") { ttl = Int(sub.dropFirst(8)) ?? 0 }
                        }
                    }
                    dbMap[dbIdx] = (k, exp, ttl)
                }
            } else if str.hasPrefix("DB0_SIZE|") {
                let sizeStr = str.dropFirst(9).trimmingCharacters(in: .whitespacesAndNewlines)
                if let count = Int(sizeStr), count > 0 {
                    if (dbMap[0]?.keys ?? 0) == 0 {
                        dbMap[0] = (count, 0, 0)
                    }
                }
            }
        }

        var result: [ValkeyDBInfo] = []
        for i in 0..<16 {
            let stat = dbMap[i]
            result.append(ValkeyDBInfo(
                index: i,
                name: "db\(i)",
                keysCount: stat?.keys ?? 0,
                expiresCount: stat?.expires ?? 0,
                avgTTL: stat?.ttl ?? 0
            ))
        }
        return result
    }

    func valkeyScanKeys(instance: ValkeyInstance, db: Int, match: String, count: Int = 100, cursor: String = "0") async throws -> (nextCursor: String, keys: [ValkeyKeyItem]) {
        let header = valkeyScriptHeader(pass: instance.password)
        let pat = match.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "*" : match.trimmingCharacters(in: .whitespacesAndNewlines)
        let safePat = pat.replacingOccurrences(of: "\"", with: "\\\"")
        let cur = cursor.isEmpty ? "0" : cursor

        let script = """
        \(header)
        CUR='\(cur)'
        PAT='\(safePat)'
        CNT=\(count)

        # 1. Fast atomic SCAN via Redis/Valkey Lua scripting (1 millisecond, zero subprocess overhead)
        LUA_SCRIPT="local cur = ARGV[1]; local pat = ARGV[2]; local cnt = tonumber(ARGV[3]) or 100; local all_keys = {}; local rounds = 0; while rounds < 10 do rounds = rounds + 1; local res = redis.call('SCAN', cur, 'MATCH', pat, 'COUNT', cnt); cur = res[1]; local ks = res[2]; for _, k in ipairs(ks) do table.insert(all_keys, k); end; if cur == '0' or #all_keys >= cnt then break; end; end; local out = {'LUA_CUR', cur}; for _, k in ipairs(all_keys) do local t = redis.call('TYPE', k)['ok'] or 'string'; local ttl = redis.call('TTL', k); table.insert(out, 'LUA_KEY'); table.insert(out, k); table.insert(out, t); table.insert(out, tostring(ttl)); end; return out;"

        LUA_OUT=$(EXEC_CLI --raw -n \(db) EVAL "$LUA_SCRIPT" 0 "$CUR" "$PAT" "$CNT" 2>&1 | grep -v -i "warning: using a password" | tr -d '\\r')

        if echo "$LUA_OUT" | grep -qiE "NOAUTH|Authentication required"; then
            echo "ERR=NOAUTH"
            exit 1
        fi
        if echo "$LUA_OUT" | grep -qiE "WRONGPASS|invalid username-password"; then
            echo "ERR=WRONGPASS"
            exit 1
        fi

        if echo "$LUA_OUT" | grep -q "LUA_CUR"; then
            printf "%s\\n" "$LUA_OUT"
            exit 0
        fi

        # 2. Resilient CLI SCAN fallback if Lua is disabled or restricted
        FOUND=0
        ROUNDS=0

        while [ "$ROUNDS" -lt 10 ]; do
            ROUNDS=$((ROUNDS + 1))
            RAW_OUT=$(EXEC_CLI --raw -n \(db) SCAN "$CUR" MATCH "$PAT" COUNT "$CNT" 2>&1)
            SCAN_STATUS=$?
            CLEAN_OUT=$(printf "%s\\n" "$RAW_OUT" | grep -v -i "warning: using a password" | tr -d '\\r')

            if echo "$CLEAN_OUT" | grep -qiE "NOAUTH|Authentication required"; then
                echo "ERR=NOAUTH"
                exit 1
            fi
            if echo "$CLEAN_OUT" | grep -qiE "WRONGPASS|invalid username-password"; then
                echo "ERR=WRONGPASS"
                exit 1
            fi
            if [ "$SCAN_STATUS" -ne 0 ]; then
                echo "$CLEAN_OUT"
                exit "$SCAN_STATUS"
            fi

            NEXT_CUR=$(echo "$CLEAN_OUT" | head -n 1 | tr -d '\\r\\n')
            KEYS_CHUNK=$(echo "$CLEAN_OUT" | sed 1d)

            if [ -n "$KEYS_CHUNK" ]; then
                FOUND=1
                printf "%s\\n" "$KEYS_CHUNK" | while IFS= read -r k; do
                    [ -z "$k" ] && continue
                    t=$(EXEC_CLI --raw -n \(db) TYPE "$k" 2>/dev/null || echo "string")
                    ttl=$(EXEC_CLI --raw -n \(db) TTL "$k" 2>/dev/null || echo "-1")
                    kb64=$(printf "%s" "$k" | base64 | tr -d '\\n\\r')
                    echo "ENTRY|$kb64|$t|$ttl|-1"
                done
            fi

            CUR="$NEXT_CUR"
            [ "$CUR" = "0" ] && break
            [ "$FOUND" -eq 1 ] && break
        done

        echo "NEXT_CURSOR:$CUR"
        """

        let out = try await valkeyExecScript(instance: instance, scriptContent: script, timeout: 25)
        var keys: [ValkeyKeyItem] = []
        var nextCursor = "0"

        let cleanOut = out.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = cleanOut.components(separatedBy: "\n")
        var i = 0

        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if line == "LUA_CUR" {
                if i + 1 < lines.count {
                    nextCursor = lines[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                    i += 2
                    continue
                }
            } else if line == "LUA_KEY" {
                if i + 3 < lines.count {
                    let keyName = lines[i + 1]
                    let type = lines[i + 2].trimmingCharacters(in: .whitespacesAndNewlines)
                    let ttl = Int64(lines[i + 3].trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
                    keys.append(ValkeyKeyItem(
                        key: keyName,
                        type: type.isEmpty ? "string" : type,
                        ttl: ttl,
                        memoryUsage: nil,
                        length: nil
                    ))
                    i += 4
                    continue
                }
            } else if line.hasPrefix("ENTRY|") {
                let parts = line.components(separatedBy: "|")
                if parts.count >= 5 {
                    let keyName: String
                    if let data = Data(base64Encoded: parts[1]), let decoded = String(data: data, encoding: .utf8) {
                        keyName = decoded
                    } else {
                        keyName = parts[1]
                    }
                    let type = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
                    let ttl = Int64(parts[3].trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
                    let mem = Int64(parts[4].trimmingCharacters(in: .whitespacesAndNewlines))
                    keys.append(ValkeyKeyItem(
                        key: keyName,
                        type: type.isEmpty ? "string" : type,
                        ttl: ttl,
                        memoryUsage: (mem != nil && mem! >= 0) ? mem : nil,
                        length: nil
                    ))
                }
            } else if line.hasPrefix("NEXT_CURSOR:") {
                nextCursor = String(line.dropFirst(12)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            i += 1
        }
        return (nextCursor, keys)
    }

    func valkeyGetKeyDetail(instance: ValkeyInstance, db: Int, key: String) async throws -> ValkeyKeyDetail {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()

        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)

        TYPE=$(EXEC_CLI --raw -n \(db) TYPE "$KEY" 2>&1 | grep -v -i "warning: using a password" | tr -d '\\r\\n')
        [ -z "$TYPE" ] && TYPE="string"
        TTL=$(EXEC_CLI --raw -n \(db) TTL "$KEY" 2>&1 | grep -v -i "warning: using a password" | tr -d '\\r\\n')
        [ -z "$TTL" ] && TTL="-1"
        MEM=$(EXEC_CLI --raw -n \(db) MEMORY USAGE "$KEY" 2>/dev/null | grep -v -i "warning: using a password" | tr -d '\\r\\n')
        [ -z "$MEM" ] && MEM="-1"

        echo "META|$TYPE|$TTL|$MEM"

        case "$TYPE" in
          string)
            LEN=$(EXEC_CLI --raw -n \(db) STRLEN "$KEY" 2>/dev/null | tr -d '\\r\\n')
            echo "LEN|$LEN"
            echo "DATA_B64_START"
            EXEC_CLI --raw -n \(db) GET "$KEY" 2>/dev/null | base64 | tr -d '\\r'
            printf "\\nDATA_B64_END\\n"
            ;;
          hash)
            LEN=$(EXEC_CLI --raw -n \(db) HLEN "$KEY" 2>/dev/null | tr -d '\\r\\n')
            echo "LEN|$LEN"
            echo "HASH_START"
            EXEC_CLI --raw -n \(db) HGETALL "$KEY" 2>/dev/null | tr -d '\\r' | while IFS= read -r line; do
              printf "%s" "$line" | base64 | tr -d '\\n\\r'
              printf "\\n"
            done
            echo "HASH_END"
            ;;
          list)
            LEN=$(EXEC_CLI --raw -n \(db) LLEN "$KEY" 2>/dev/null | tr -d '\\r\\n')
            echo "LEN|$LEN"
            echo "LIST_START"
            EXEC_CLI --raw -n \(db) LRANGE "$KEY" 0 99 2>/dev/null | tr -d '\\r' | while IFS= read -r line; do
              printf "%s" "$line" | base64 | tr -d '\\n\\r'
              printf "\\n"
            done
            echo "LIST_END"
            ;;
          set)
            LEN=$(EXEC_CLI --raw -n \(db) SCARD "$KEY" 2>/dev/null | tr -d '\\r\\n')
            echo "LEN|$LEN"
            echo "SET_START"
            EXEC_CLI --raw -n \(db) SMEMBERS "$KEY" 2>/dev/null | tr -d '\\r' | while IFS= read -r line; do
              printf "%s" "$line" | base64 | tr -d '\\n\\r'
              printf "\\n"
            done
            echo "SET_END"
            ;;
          zset)
            LEN=$(EXEC_CLI --raw -n \(db) ZCARD "$KEY" 2>/dev/null | tr -d '\\r\\n')
            echo "LEN|$LEN"
            echo "ZSET_START"
            EXEC_CLI --raw -n \(db) ZRANGE "$KEY" 0 99 WITHSCORES 2>/dev/null | tr -d '\\r' | while IFS= read -r line; do
              printf "%s" "$line" | base64 | tr -d '\\n\\r'
              printf "\\n"
            done
            echo "ZSET_END"
            ;;
          stream)
            LEN=$(EXEC_CLI --raw -n \(db) XLEN "$KEY" 2>/dev/null | tr -d '\\r\\n')
            echo "LEN|$LEN"
            echo "STREAM_START"
            EXEC_CLI -n \(db) XREVRANGE "$KEY" + - COUNT 30 2>/dev/null | tr -d '\\r'
            echo "STREAM_END"
            ;;
          *)
            echo "DATA_B64_START"
            EXEC_CLI --raw -n \(db) GET "$KEY" 2>/dev/null | base64 | tr -d '\\r'
            printf "\\nDATA_B64_END\\n"
            ;;
        esac
        """

        let out = try await valkeyExecScript(instance: instance, scriptContent: script, timeout: 25)

        var type = "string"
        var ttl: Int64 = -1
        var mem: Int64? = nil
        var length = 0
        var stringVal: String? = nil
        var hashEntries: [ValkeyHashEntry]? = nil
        var listItems: [ValkeyListEntry]? = nil
        var setMembers: [String]? = nil
        var zsetEntries: [ValkeyZSetEntry]? = nil
        let streamEntries: [ValkeyStreamEntry]? = nil

        let cleanOut = out.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = cleanOut.components(separatedBy: "\n")
        var mode = ""
        var collectedLines: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("META|") {
                let parts = trimmed.components(separatedBy: "|")
                if parts.count >= 4 {
                    type = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    ttl = Int64(parts[2].trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
                    let m = Int64(parts[3].trimmingCharacters(in: .whitespacesAndNewlines))
                    mem = (m != nil && m! >= 0) ? m : nil
                }
            } else if trimmed.hasPrefix("LEN|") {
                length = Int(trimmed.dropFirst(4).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            } else if trimmed == "DATA_B64_START" {
                mode = "DATA_B64"
                collectedLines = []
            } else if trimmed == "DATA_B64_END" {
                mode = ""
                let b64Str = collectedLines.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if let d = Data(base64Encoded: b64Str) {
                    stringVal = String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
                } else if !b64Str.isEmpty {
                    stringVal = b64Str
                }
            } else if trimmed == "DATA_START" {
                mode = "DATA"
                collectedLines = []
            } else if trimmed == "DATA_END" {
                mode = ""
                stringVal = collectedLines.joined(separator: "\n")
            } else if trimmed == "HASH_START" {
                mode = "HASH"
                collectedLines = []
            } else if trimmed == "HASH_END" {
                mode = ""
                var decoded: [String] = []
                for b64 in collectedLines {
                    let b64Trimmed = b64.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let d = Data(base64Encoded: b64Trimmed), let s = String(data: d, encoding: .utf8) {
                        decoded.append(s)
                    }
                }
                var entries: [ValkeyHashEntry] = []
                var i = 0
                while i + 1 < decoded.count {
                    entries.append(ValkeyHashEntry(field: decoded[i], value: decoded[i + 1]))
                    i += 2
                }
                hashEntries = entries
            } else if trimmed == "LIST_START" {
                mode = "LIST"
                collectedLines = []
            } else if trimmed == "LIST_END" {
                mode = ""
                var entries: [ValkeyListEntry] = []
                for (idx, b64) in collectedLines.enumerated() {
                    let b64Trimmed = b64.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let d = Data(base64Encoded: b64Trimmed), let s = String(data: d, encoding: .utf8) {
                        entries.append(ValkeyListEntry(index: idx, value: s))
                    }
                }
                listItems = entries
            } else if trimmed == "SET_START" {
                mode = "SET"
                collectedLines = []
            } else if trimmed == "SET_END" {
                mode = ""
                var members: [String] = []
                for b64 in collectedLines {
                    let b64Trimmed = b64.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let d = Data(base64Encoded: b64Trimmed), let s = String(data: d, encoding: .utf8) {
                        members.append(s)
                    }
                }
                setMembers = members
            } else if trimmed == "ZSET_START" {
                mode = "ZSET"
                collectedLines = []
            } else if trimmed == "ZSET_END" {
                mode = ""
                var decoded: [String] = []
                for b64 in collectedLines {
                    let b64Trimmed = b64.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let d = Data(base64Encoded: b64Trimmed), let s = String(data: d, encoding: .utf8) {
                        decoded.append(s)
                    }
                }
                var entries: [ValkeyZSetEntry] = []
                var i = 0
                while i + 1 < decoded.count {
                    let member = decoded[i]
                    let score = Double(decoded[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0.0
                    entries.append(ValkeyZSetEntry(score: score, member: member))
                    i += 2
                }
                zsetEntries = entries
            } else if trimmed == "STREAM_START" {
                mode = "STREAM"
                collectedLines = []
            } else if trimmed == "STREAM_END" {
                mode = ""
                stringVal = collectedLines.joined(separator: "\n")
            } else if !mode.isEmpty {
                collectedLines.append(mode == "DATA" ? line : trimmed)
            }
        }

        return ValkeyKeyDetail(
            key: key,
            type: type,
            ttl: ttl,
            memoryUsage: mem,
            length: length,
            stringValue: stringVal,
            hashFields: hashEntries,
            listItems: listItems,
            setMembers: setMembers,
            zsetMembers: zsetEntries,
            streamEntries: streamEntries,
            rawOutput: cleanOut
        )
    }

    func valkeySetString(instance: ValkeyInstance, db: Int, key: String, value: String, ttl: Int64? = nil) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let valB64 = Data(value.utf8).base64EncodedString()
        let expCmd: String
        if let ttl, ttl > 0 {
            expCmd = "EXEC_CLI -n \(db) EXPIRE \"$KEY\" \(ttl) >/dev/null"
        } else {
            expCmd = ""
        }

        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        VAL=$(echo '\(valB64)' | base64 -d)
        echo "$VAL" | EXEC_CLI -x -n \(db) SET "$KEY" >/dev/null
        \(expCmd)
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeyDeleteKey(instance: ValkeyInstance, db: Int, key: String) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        EXEC_CLI -n \(db) DEL "$KEY" >/dev/null
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeyRenameKey(instance: ValkeyInstance, db: Int, oldKey: String, newKey: String) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let oldB64 = Data(oldKey.utf8).base64EncodedString()
        let newB64 = Data(newKey.utf8).base64EncodedString()
        let script = """
        \(header)
        OLDK=$(echo '\(oldB64)' | base64 -d)
        NEWK=$(echo '\(newB64)' | base64 -d)
        EXEC_CLI -n \(db) RENAME "$OLDK" "$NEWK"
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeySetTTL(instance: ValkeyInstance, db: Int, key: String, ttl: Int64) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        EXEC_CLI -n \(db) EXPIRE "$KEY" \(ttl)
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeyPersistKey(instance: ValkeyInstance, db: Int, key: String) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        EXEC_CLI -n \(db) PERSIST "$KEY"
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeyHashSetField(instance: ValkeyInstance, db: Int, key: String, field: String, value: String) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let fieldB64 = Data(field.utf8).base64EncodedString()
        let valB64 = Data(value.utf8).base64EncodedString()
        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        FLD=$(echo '\(fieldB64)' | base64 -d)
        VAL=$(echo '\(valB64)' | base64 -d)
        EXEC_CLI -n \(db) HSET "$KEY" "$FLD" "$VAL"
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeyHashDeleteField(instance: ValkeyInstance, db: Int, key: String, field: String) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let fieldB64 = Data(field.utf8).base64EncodedString()
        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        FLD=$(echo '\(fieldB64)' | base64 -d)
        EXEC_CLI -n \(db) HDEL "$KEY" "$FLD"
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeyListPush(instance: ValkeyInstance, db: Int, key: String, value: String, toTail: Bool) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let valB64 = Data(value.utf8).base64EncodedString()
        let cmd = toTail ? "RPUSH" : "LPUSH"
        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        VAL=$(echo '\(valB64)' | base64 -d)
        EXEC_CLI -n \(db) \(cmd) "$KEY" "$VAL"
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeySetAddMember(instance: ValkeyInstance, db: Int, key: String, member: String) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let memB64 = Data(member.utf8).base64EncodedString()
        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        MEM=$(echo '\(memB64)' | base64 -d)
        EXEC_CLI -n \(db) SADD "$KEY" "$MEM"
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeySetRemoveMember(instance: ValkeyInstance, db: Int, key: String, member: String) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let memB64 = Data(member.utf8).base64EncodedString()
        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        MEM=$(echo '\(memB64)' | base64 -d)
        EXEC_CLI -n \(db) SREM "$KEY" "$MEM"
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeyZSetAddMember(instance: ValkeyInstance, db: Int, key: String, member: String, score: Double) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let memB64 = Data(member.utf8).base64EncodedString()
        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        MEM=$(echo '\(memB64)' | base64 -d)
        EXEC_CLI -n \(db) ZADD "$KEY" \(score) "$MEM"
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeyZSetRemoveMember(instance: ValkeyInstance, db: Int, key: String, member: String) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let keyB64 = Data(key.utf8).base64EncodedString()
        let memB64 = Data(member.utf8).base64EncodedString()
        let script = """
        \(header)
        KEY=$(echo '\(keyB64)' | base64 -d)
        MEM=$(echo '\(memB64)' | base64 -d)
        EXEC_CLI -n \(db) ZREM "$KEY" "$MEM"
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeyFlushDB(instance: ValkeyInstance, db: Int) async throws {
        let header = valkeyScriptHeader(pass: instance.password)
        let script = """
        \(header)
        EXEC_CLI -n \(db) FLUSHDB
        """
        _ = try await valkeyExecScript(instance: instance, scriptContent: script)
    }

    func valkeyRawCLI(instance: ValkeyInstance, db: Int, command: String) async throws -> String {
        let header = valkeyScriptHeader(pass: instance.password)
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty else { return "" }
        let cmdB64 = Data(trimmedCmd.utf8).base64EncodedString()

        let script = """
        \(header)
        CMD=$(echo '\(cmdB64)' | base64 -d)
        eval "EXEC_CLI -n \(db) $CMD" 2>&1 | grep -v -i "warning: using a password" | tr -d '\\r'
        """
        return try await valkeyExecScript(instance: instance, scriptContent: script, timeout: 30)
    }

    // MARK: - Swap Memory Management

    func fetchSwapOverview() async throws -> SwapOverview {
        let script = #"""
        set +e
        st=$(awk '/SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
        sf=$(awk '/SwapFree:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
        st_b=$(( ${st:-0} * 1024 ))
        sf_b=$(( ${sf:-0} * 1024 ))
        su_b=$(( st_b > sf_b ? st_b - sf_b : 0 ))
        swappiness=$(cat /proc/sys/vm/swappiness 2>/dev/null || echo 60)
        root_avail_kb=$(df -Pk / 2>/dev/null | awk 'NR==2 {print $4}' || echo 0)
        root_avail_b=$(( ${root_avail_kb:-0} * 1024 ))

        printf 'TOTAL=%s\nUSED=%s\nFREE=%s\nSWAPPINESS=%s\nROOT_AVAIL=%s\n' \
          "$st_b" "$su_b" "$sf_b" "$swappiness" "$root_avail_b"

        if command -v swapon >/dev/null 2>&1 && swapon --show=NAME,TYPE,SIZE,USED,PRIO --bytes --noheadings >/tmp/.sctl_swaps 2>/dev/null; then
          while read -r name type size used prio; do
            [ -z "$name" ] && continue
            in_fstab=$(awk -v p="$name" '$1 == p && $3 == "swap" {found=1} END {print found+0}' /etc/fstab 2>/dev/null)
            printf 'ENTRY=%s|%s|%s|%s|%s|%s\n' "$name" "$type" "${size:-0}" "${used:-0}" "${prio:--2}" "${in_fstab:-0}"
          done < /tmp/.sctl_swaps
          rm -f /tmp/.sctl_swaps 2>/dev/null || true
        elif [ -r /proc/swaps ]; then
          awk 'NR>1 {print $1, $2, $3*1024, $4*1024, $5}' /proc/swaps | while read -r name type size used prio; do
            [ -z "$name" ] && continue
            in_fstab=$(awk -v p="$name" '$1 == p && $3 == "swap" {found=1} END {print found+0}' /etc/fstab 2>/dev/null)
            printf 'ENTRY=%s|%s|%s|%s|%s|%s\n' "$name" "$type" "${size:-0}" "${used:-0}" "${prio:--2}" "${in_fstab:-0}"
          done
        fi
        """#
        let output = try await exec(script, timeout: 20)
        var overview = SwapOverview()
        for rawLine in output.split(separator: "\n") {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("TOTAL=") {
                overview.totalBytes = Int64(line.dropFirst(6)) ?? 0
            } else if line.hasPrefix("USED=") {
                overview.usedBytes = Int64(line.dropFirst(5)) ?? 0
            } else if line.hasPrefix("FREE=") {
                overview.freeBytes = Int64(line.dropFirst(5)) ?? 0
            } else if line.hasPrefix("SWAPPINESS=") {
                overview.swappiness = Int(line.dropFirst(11)) ?? 60
            } else if line.hasPrefix("ROOT_AVAIL=") {
                overview.rootAvailableBytes = Int64(line.dropFirst(11)) ?? 0
            } else if line.hasPrefix("ENTRY=") {
                let parts = line.dropFirst(6).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                if parts.count >= 6 {
                    overview.entries.append(SwapDeviceEntry(
                        name: parts[0],
                        type: parts[1],
                        sizeBytes: Int64(parts[2]) ?? 0,
                        usedBytes: Int64(parts[3]) ?? 0,
                        priority: Int(parts[4]) ?? -2,
                        isPersistedInFstab: parts[5] == "1"
                    ))
                }
            }
        }
        return overview
    }

    func addSwapMemory(
        sizeMB: Int,
        path: String = "/swapfile",
        persistFstab: Bool = true,
        swappiness: Int? = nil,
        replaceExisting: Bool = false
    ) async throws -> SwapOperationResult {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedPath.hasPrefix("/"),
              trimmedPath.count > 1,
              !trimmedPath.contains(".."),
              trimmedPath.range(of: #"^/[A-Za-z0-9._/-]+$"#, options: .regularExpression) != nil else {
            throw RemoteError.failed("Invalid swap file path '\(path)'. Use an absolute path like /swapfile.")
        }
        guard sizeMB >= 128 && sizeMB <= 262_144 else {
            throw RemoteError.failed("Swap size must be between 128 MB and 256 GB.")
        }

        let pathB64 = Data(trimmedPath.utf8).base64EncodedString()
        let swappinessVal = swappiness.map { min(100, max(0, $0)) }

        let script = """
        set +e
        SWAP_PATH=$(echo '\(pathB64)' | base64 -d)
        SIZE_MB=\(sizeMB)
        PERSIST=\(persistFstab ? 1 : 0)
        REPLACE=\(replaceExisting ? 1 : 0)
        SWAPPINESS=\(swappinessVal.map(String.init) ?? "")

        run_priv() {
          if [ "$(id -u 2>/dev/null || echo 1000)" -eq 0 ]; then
            "$@"
          else
            sudo -n "$@"
          fi
        }

        if [ "$(id -u 2>/dev/null || echo 1000)" -ne 0 ] && ! sudo -n true 2>/dev/null; then
          echo "STATUS=NO_PRIVS"
          exit 0
        fi

        if [ -d "$SWAP_PATH" ]; then
          echo "STATUS=IS_DIR"
          exit 0
        fi

        PARENT_DIR=$(dirname "$SWAP_PATH")
        if [ ! -d "$PARENT_DIR" ]; then
          run_priv mkdir -p "$PARENT_DIR" 2>/dev/null || true
        fi

        # Check if path already exists
        if [ -e "$SWAP_PATH" ]; then
          if [ "$REPLACE" -eq 0 ]; then
            echo "STATUS=EXISTS"
            exit 0
          fi
          if grep -qE "^${SWAP_PATH}[[:space:]]" /proc/swaps 2>/dev/null; then
            echo "LOG=Disabling existing swap at $SWAP_PATH..."
            off_err=$(run_priv swapoff "$SWAP_PATH" 2>&1)
            if [ $? -ne 0 ]; then
              echo "STATUS=SWAPOFF_FAILED"
              echo "ERR=$off_err"
              exit 0
            fi
          fi
          run_priv rm -f "$SWAP_PATH"
        fi

        # Verify disk headroom (requested + 256MB safety margin)
        avail_kb=$(df -Pk "$PARENT_DIR" 2>/dev/null | awk 'NR==2 {print $4}' || echo 0)
        needed_kb=$(( SIZE_MB * 1024 + 262144 ))
        if [ "${avail_kb:-0}" -lt "$needed_kb" ]; then
          echo "STATUS=NO_SPACE"
          echo "AVAIL_KB=${avail_kb:-0}"
          echo "NEEDED_KB=$needed_kb"
          exit 0
        fi

        fstype=$(df -PT "$PARENT_DIR" 2>/dev/null | awk 'NR==2 {print $2}' || echo "")
        echo "LOG=Allocating ${SIZE_MB} MB swap file at $SWAP_PATH (fs: ${fstype:-unknown})..."

        created=0
        if [ "$fstype" = "btrfs" ]; then
          if command -v btrfs >/dev/null 2>&1 && btrfs filesystem mkswapfile --help >/dev/null 2>&1; then
            out=$(run_priv btrfs filesystem mkswapfile --size "${SIZE_MB}m" "$SWAP_PATH" 2>&1)
            if [ $? -eq 0 ]; then
              created=1
              echo "LOG=Created Btrfs swapfile using btrfs filesystem mkswapfile"
            fi
          fi
          if [ "$created" -eq 0 ]; then
            run_priv truncate -s 0 "$SWAP_PATH"
            run_priv chattr +C "$SWAP_PATH" 2>/dev/null || true
            dd_out=$(run_priv dd if=/dev/zero of="$SWAP_PATH" bs=1M count="$SIZE_MB" 2>&1)
            if [ $? -eq 0 ]; then
              created=1
              echo "LOG=Allocated zero-filled NOCOW file via dd"
            else
              echo "ERR=$dd_out"
            fi
          fi
        else
          if command -v fallocate >/dev/null 2>&1; then
            fall_out=$(run_priv fallocate -l "${SIZE_MB}M" "$SWAP_PATH" 2>&1)
            if [ $? -eq 0 ]; then
              created=1
              echo "LOG=Allocated ${SIZE_MB} MB via fallocate"
            else
              echo "LOG=fallocate failed (${fall_out}), falling back to dd..."
            fi
          fi
          if [ "$created" -eq 0 ]; then
            dd_out=$(run_priv dd if=/dev/zero of="$SWAP_PATH" bs=1M count="$SIZE_MB" 2>&1)
            if [ $? -eq 0 ]; then
              created=1
              echo "LOG=Allocated ${SIZE_MB} MB via dd"
            else
              echo "ERR=$dd_out"
            fi
          fi
        fi

        if [ "$created" -eq 0 ]; then
          run_priv rm -f "$SWAP_PATH" 2>/dev/null || true
          echo "STATUS=ALLOC_FAILED"
          exit 0
        fi

        run_priv chmod 600 "$SWAP_PATH"
        mk_out=$(run_priv mkswap "$SWAP_PATH" 2>&1)
        if [ $? -ne 0 ]; then
          run_priv rm -f "$SWAP_PATH" 2>/dev/null || true
          echo "STATUS=MKSWAP_FAILED"
          echo "ERR=$mk_out"
          exit 0
        fi
        echo "LOG=Formatted swap signature (mkswap)"

        on_out=$(run_priv swapon "$SWAP_PATH" 2>&1)
        if [ $? -ne 0 ]; then
          echo "LOG=swapon failed (${on_out}); retrying with dd-allocated file..."
          run_priv rm -f "$SWAP_PATH" 2>/dev/null || true
          dd_out=$(run_priv dd if=/dev/zero of="$SWAP_PATH" bs=1M count="$SIZE_MB" 2>&1)
          if [ $? -ne 0 ]; then
            run_priv rm -f "$SWAP_PATH" 2>/dev/null || true
            echo "STATUS=SWAPON_FAILED"
            echo "ERR=$on_out | $dd_out"
            exit 0
          fi
          run_priv chmod 600 "$SWAP_PATH"
          run_priv mkswap "$SWAP_PATH" >/dev/null 2>&1
          on_out2=$(run_priv swapon "$SWAP_PATH" 2>&1)
          if [ $? -ne 0 ]; then
            run_priv rm -f "$SWAP_PATH" 2>/dev/null || true
            echo "STATUS=SWAPON_FAILED"
            echo "ERR=$on_out2"
            exit 0
          fi
        fi
        echo "LOG=Activated swap at $SWAP_PATH (swapon)"

        if [ "$PERSIST" -eq 1 ] && [ -f /etc/fstab ]; then
          if [ ! -f /etc/fstab.serverctl.bak ]; then
            run_priv cp /etc/fstab /etc/fstab.serverctl.bak 2>/dev/null || true
          fi
          tmp_fstab=$(mktemp)
          awk -v p="$SWAP_PATH" '$1 != p {print}' /etc/fstab > "$tmp_fstab"
          printf '%s none swap sw 0 0\\n' "$SWAP_PATH" >> "$tmp_fstab"
          run_priv cp "$tmp_fstab" /etc/fstab
          run_priv chmod 644 /etc/fstab
          rm -f "$tmp_fstab"
          echo "LOG=Added persistent entry to /etc/fstab"
        fi

        if [ -n "$SWAPPINESS" ]; then
          run_priv sysctl -w "vm.swappiness=$SWAPPINESS" >/dev/null 2>&1
          if [ -d /etc/sysctl.d ]; then
            printf 'vm.swappiness=%s\n' "$SWAPPINESS" | run_priv tee /etc/sysctl.d/99-serverctl-swap.conf >/dev/null 2>&1
          fi
          echo "LOG=Configured vm.swappiness=$SWAPPINESS"
        fi

        echo "STATUS=OK"
        """
        let res = await execAllowFail(script, timeout: 120)
        var status = "UNKNOWN"
        var errDetail = ""
        var availKb: Int64 = 0
        var neededKb: Int64 = 0
        var logs: [String] = []

        for rawLine in res.stdout.split(separator: "\n") {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("STATUS=") {
                status = String(line.dropFirst(7))
            } else if line.hasPrefix("ERR=") {
                errDetail = String(line.dropFirst(4))
            } else if line.hasPrefix("LOG=") {
                logs.append(String(line.dropFirst(4)))
            } else if line.hasPrefix("AVAIL_KB=") {
                availKb = Int64(line.dropFirst(9)) ?? 0
            } else if line.hasPrefix("NEEDED_KB=") {
                neededKb = Int64(line.dropFirst(10)) ?? 0
            }
        }

        switch status {
        case "OK":
            let sizeText = Formatters.bytes(Int64(sizeMB) * 1024 * 1024)
            return SwapOperationResult(
                success: true,
                message: "Added \(sizeText) swap memory at \(trimmedPath).",
                logs: logs
            )
        case "NO_PRIVS":
            throw RemoteError.failed("Root or sudo privileges are required to add swap memory.")
        case "IS_DIR":
            throw RemoteError.failed("Target path \(trimmedPath) is a directory.")
        case "EXISTS":
            throw RemoteError.failed("A file already exists at \(trimmedPath). Choose another path (e.g. /swapfile2) or enable 'Replace existing'.")
        case "NO_SPACE":
            throw RemoteError.failed("Insufficient disk space. Available: \(Formatters.bytes(availKb * 1024)), required (including 256 MB safety buffer): \(Formatters.bytes(neededKb * 1024)).")
        case "SWAPOFF_FAILED":
            throw RemoteError.failed("Could not disable existing swap at \(trimmedPath): \(errDetail)")
        case "ALLOC_FAILED", "MKSWAP_FAILED", "SWAPON_FAILED":
            throw RemoteError.failed("Failed to enable swap at \(trimmedPath): \(errDetail.isEmpty ? res.stderr : errDetail)")
        default:
            let msg = [res.stderr, res.stdout].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            throw RemoteError.failed(msg.isEmpty ? "Unexpected error creating swap." : msg)
        }
    }

    func removeSwapMemory(path: String) async throws -> SwapOperationResult {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedPath.hasPrefix("/"),
              trimmedPath.count > 1,
              !trimmedPath.contains(".."),
              trimmedPath.range(of: #"^/[A-Za-z0-9._/-]+$"#, options: .regularExpression) != nil else {
            throw RemoteError.failed("Invalid swap path '\(path)'.")
        }
        let pathB64 = Data(trimmedPath.utf8).base64EncodedString()
        let script = """
        set +e
        SWAP_PATH=$(echo '\(pathB64)' | base64 -d)

        run_priv() {
          if [ "$(id -u 2>/dev/null || echo 1000)" -eq 0 ]; then
            "$@"
          else
            sudo -n "$@"
          fi
        }

        if [ "$(id -u 2>/dev/null || echo 1000)" -ne 0 ] && ! sudo -n true 2>/dev/null; then
          echo "STATUS=NO_PRIVS"
          exit 0
        fi

        if grep -qE "^${SWAP_PATH}[[:space:]]" /proc/swaps 2>/dev/null; then
          off_err=$(run_priv swapoff "$SWAP_PATH" 2>&1)
          if [ $? -ne 0 ]; then
            echo "STATUS=SWAPOFF_FAILED"
            echo "ERR=$off_err"
            exit 0
          fi
          echo "LOG=Deactivated swap $SWAP_PATH (swapoff)"
        fi

        if [ -f /etc/fstab ]; then
          tmp_fstab=$(mktemp)
          awk -v p="$SWAP_PATH" '$1 != p {print}' /etc/fstab > "$tmp_fstab"
          run_priv cp "$tmp_fstab" /etc/fstab
          run_priv chmod 644 /etc/fstab
          rm -f "$tmp_fstab"
          echo "LOG=Removed $SWAP_PATH entry from /etc/fstab"
        fi

        if [ -f "$SWAP_PATH" ] && [ ! -b "$SWAP_PATH" ]; then
          run_priv rm -f "$SWAP_PATH"
          echo "LOG=Deleted swap file $SWAP_PATH"
        fi

        echo "STATUS=OK"
        """
        let res = await execAllowFail(script, timeout: 60)
        var status = "UNKNOWN"
        var errDetail = ""
        var logs: [String] = []
        for rawLine in res.stdout.split(separator: "\n") {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("STATUS=") { status = String(line.dropFirst(7)) }
            else if line.hasPrefix("ERR=") { errDetail = String(line.dropFirst(4)) }
            else if line.hasPrefix("LOG=") { logs.append(String(line.dropFirst(4))) }
        }
        switch status {
        case "OK":
            return SwapOperationResult(success: true, message: "Removed swap memory \(trimmedPath).", logs: logs)
        case "NO_PRIVS":
            throw RemoteError.failed("Root or sudo privileges are required to remove swap memory.")
        case "SWAPOFF_FAILED":
            throw RemoteError.failed("Failed to turn off swap \(trimmedPath): \(errDetail)")
        default:
            throw RemoteError.failed(errDetail.isEmpty ? "Failed to remove swap \(trimmedPath)." : errDetail)
        }
    }

    func setSwappiness(_ value: Int) async throws -> SwapOperationResult {
        let clamped = min(100, max(0, value))
        let script = """
        set +e
        run_priv() {
          if [ "$(id -u 2>/dev/null || echo 1000)" -eq 0 ]; then
            "$@"
          else
            sudo -n "$@"
          fi
        }
        if [ "$(id -u 2>/dev/null || echo 1000)" -ne 0 ] && ! sudo -n true 2>/dev/null; then
          echo "STATUS=NO_PRIVS"
          exit 0
        fi
        out=$(run_priv sysctl -w "vm.swappiness=\(clamped)" 2>&1)
        if [ $? -ne 0 ]; then
          echo "STATUS=FAILED"
          echo "ERR=$out"
          exit 0
        fi
        if [ -d /etc/sysctl.d ]; then
          printf 'vm.swappiness=%s\\n' "\(clamped)" | run_priv tee /etc/sysctl.d/99-serverctl-swap.conf >/dev/null 2>&1
        fi
        echo "STATUS=OK"
        """
        let res = await execAllowFail(script, timeout: 15)
        if res.stdout.contains("STATUS=OK") {
            return SwapOperationResult(
                success: true,
                message: "Set vm.swappiness = \(clamped) (persisted).",
                logs: ["sysctl -w vm.swappiness=\(clamped)", "Saved /etc/sysctl.d/99-serverctl-swap.conf"]
            )
        } else if res.stdout.contains("STATUS=NO_PRIVS") {
            throw RemoteError.failed("Root or sudo privileges are required to change vm.swappiness.")
        } else {
            throw RemoteError.failed("Failed to update vm.swappiness.")
        }
    }

    // MARK: - Storage & Automatic Disk Expansion

    func fetchStorageOverview(rescan: Bool = false) async throws -> StorageOverview {
        let script = """
        set +e
        run_priv() {
          if [ "$(id -u 2>/dev/null || echo 1000)" -eq 0 ]; then
            "$@"
          else
            sudo -n "$@"
          fi
        }

        if [ "\(rescan ? 1 : 0)" -eq 1 ]; then
          for f in /sys/class/block/*/device/rescan; do
            [ -e "$f" ] && run_priv sh -c "echo 1 > '$f'" 2>/dev/null || true
          done
          command -v partprobe >/dev/null 2>&1 && run_priv partprobe 2>/dev/null || true
          command -v udevadm >/dev/null 2>&1 && run_priv udevadm settle 2>/dev/null || true
        fi

        has_lvm=0
        command -v lvs >/dev/null 2>&1 && lvs --noheadings >/dev/null 2>&1 && has_lvm=1
        has_growpart=0
        command -v growpart >/dev/null 2>&1 && has_growpart=1
        echo "HAS_LVM=$has_lvm"
        echo "HAS_GROWPART=$has_growpart"

        # Physical disks
        if command -v lsblk >/dev/null 2>&1; then
          lsblk -bdno NAME,SIZE,TYPE,MODEL 2>/dev/null | while IFS= read -r line; do
            dname=$(echo "$line" | awk '{print $1}')
            dsize=$(echo "$line" | awk '{print $2}')
            dtype=$(echo "$line" | awk '{print $3}')
            dmodel=$(echo "$line" | awk '{$1=""; $2=""; $3=""; sub(/^[ \t]+/, ""); print}')
            [ "$dtype" != "disk" ] && continue
            case "$dname" in
              loop*|ram*|sr*|fd*|zram*) continue ;;
            esac
            pcount=$(lsblk -bno TYPE "/dev/$dname" 2>/dev/null | grep -c "^part$" || echo 0)
            parts_sum=$(lsblk -bdno TYPE,SIZE "/dev/$dname" 2>/dev/null | awk '$1=="part" {s+=$2} END {print s+0}')
            unalloc=0
            if [ "${pcount:-0}" -gt 0 ] && [ "${dsize:-0}" -gt "${parts_sum:-0}" ]; then
              unalloc=$(( dsize - parts_sum ))
            fi
            printf 'DISK=%s|%s|%s|%s|%s\n' "$dname" "${dsize:-0}" "${dmodel:-Virtual Disk}" "${pcount:-0}" "$unalloc"
          done
        fi

        # Mounted real filesystems
        df -PT -B1 2>/dev/null | awk 'NR>1 && $1 ~ /^\\// && $2 !~ /^(tmpfs|devtmpfs|squashfs|overlay|efivarfs|devpts|sysfs|proc|cgroup|fuse)/ && $1 !~ /^\\/dev\\/loop/ {
          gsub("%", "", $6);
          print $1"|"$2"|"$3"|"$4"|"$5"|"$6"|"$7
        }' | while IFS='|' read -r dev fstype tot used avail pct mnt; do
          # Resolve mount source cleanly if findmnt exists
          src=$(findmnt -n -o SOURCE "$mnt" 2>/dev/null || echo "$dev")
          [ -z "$src" ] && src="$dev"
          devtype=""
          pkname=""
          part_size=0
          disk_size=0
          is_lvm=0
          unalloc=0

          if command -v lsblk >/dev/null 2>&1; then
            devtype=$(lsblk -no TYPE "$src" 2>/dev/null | head -n 1)
            pkname=$(lsblk -no PKNAME "$src" 2>/dev/null | head -n 1)
            part_size=$(lsblk -bdno SIZE "$src" 2>/dev/null | head -n 1)
            part_size=${part_size:-0}
          fi

          if [ "$devtype" = "lvm" ]; then
            is_lvm=1
            if command -v lvs >/dev/null 2>&1; then
              vg=$(lvs --noheadings -o vg_name "$src" 2>/dev/null | tr -d ' ' | head -n 1)
              if [ -n "$vg" ]; then
                vg_free=$(vgs --noheadings --units B --nosuffix -o vg_free "$vg" 2>/dev/null | tr -d ' ' | cut -d. -f1 | head -n 1)
                unalloc=$(( unalloc + ${vg_free:-0} ))
                for pv in $(pvs --noheadings -o pv_name -S "vg_name=$vg" 2>/dev/null); do
                  pv_pk=$(lsblk -no PKNAME "$pv" 2>/dev/null | head -n 1)
                  if [ -n "$pv_pk" ]; then
                    pkname="$pv_pk"
                    d_sz=$(lsblk -bdno SIZE "/dev/$pv_pk" 2>/dev/null | head -n 1)
                    disk_size=${d_sz:-0}
                    p_sum=$(lsblk -bdno TYPE,SIZE "/dev/$pv_pk" 2>/dev/null | awk '$1=="part" {s+=$2} END {print s+0}')
                    if [ "${d_sz:-0}" -gt "${p_sum:-0}" ]; then
                      unalloc=$(( unalloc + d_sz - p_sum ))
                    fi
                  fi
                done
              fi
            fi
          elif [ -n "$pkname" ]; then
            disk_size=$(lsblk -bdno SIZE "/dev/$pkname" 2>/dev/null | head -n 1)
            disk_size=${disk_size:-0}
            p_sum=$(lsblk -bdno TYPE,SIZE "/dev/$pkname" 2>/dev/null | awk '$1=="part" {s+=$2} END {print s+0}')
            if [ "${disk_size:-0}" -gt "${p_sum:-0}" ]; then
              unalloc=$(( disk_size - p_sum ))
            fi
          fi

          if [ "${part_size:-0}" -gt "${tot:-0}" ]; then
            fs_gap=$(( part_size - tot ))
            if [ "$fs_gap" -gt 52428800 ]; then
              unalloc=$(( unalloc + fs_gap ))
            fi
          fi

          printf 'PART=%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' \
            "$mnt" "$src" "${pkname:-}" "$fstype" "${tot:-0}" "${used:-0}" "${avail:-0}" "${pct:-0}" "${disk_size:-0}" "${part_size:-0}" "$unalloc" "$is_lvm"
        done
        """
        let output = try await exec(script, timeout: 25)
        var overview = StorageOverview()

        for rawLine in output.split(separator: "\n") {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("HAS_LVM=") {
                overview.hasLVM = line.dropFirst(8) == "1"
            } else if line.hasPrefix("HAS_GROWPART=") {
                overview.hasGrowpart = line.dropFirst(13) == "1"
            } else if line.hasPrefix("DISK=") {
                let p = line.dropFirst(5).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                if p.count >= 5 {
                    overview.physicalDisks.append(PhysicalDiskInfo(
                        name: p[0],
                        sizeBytes: Int64(p[1]) ?? 0,
                        model: p[2].isEmpty ? "Virtual Disk" : p[2],
                        partitionsCount: Int(p[3]) ?? 0,
                        unallocatedBytes: Int64(p[4]) ?? 0
                    ))
                }
            } else if line.hasPrefix("PART=") {
                let p = line.dropFirst(5).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                if p.count >= 12 {
                    let unalloc = Int64(p[10]) ?? 0
                    overview.partitions.append(DiskPartitionInfo(
                        mountPoint: p[0],
                        device: p[1],
                        parentDisk: p[2],
                        fsType: p[3],
                        totalBytes: Int64(p[4]) ?? 0,
                        usedBytes: Int64(p[5]) ?? 0,
                        availBytes: Int64(p[6]) ?? 0,
                        usePercent: Double(p[7]) ?? 0,
                        diskSizeBytes: Int64(p[8]) ?? 0,
                        partSizeBytes: Int64(p[9]) ?? 0,
                        unallocatedBytes: unalloc,
                        isLVM: p[11] == "1",
                        canExpand: unalloc >= 52_428_800 // >= 50 MB expandable
                    ))
                }
            }
        }
        return overview
    }

    func autoExpandStorage(mountPoint: String? = "/") async throws -> StorageExpandResult {
        let targetMount = (mountPoint ?? "/").trimmingCharacters(in: .whitespacesAndNewlines)
        guard targetMount.hasPrefix("/"),
              !targetMount.contains(".."),
              targetMount.range(of: #"^/[A-Za-z0-9._/-]*$"#, options: .regularExpression) != nil else {
            throw RemoteError.failed("Invalid mount point '\(targetMount)'.")
        }
        let mntB64 = Data(targetMount.utf8).base64EncodedString()

        let script = """
        set +e
        TARGET_MNT=$(echo '\(mntB64)' | base64 -d)

        run_priv() {
          if [ "$(id -u 2>/dev/null || echo 1000)" -eq 0 ]; then
            "$@"
          else
            sudo -n "$@"
          fi
        }

        if [ "$(id -u 2>/dev/null || echo 1000)" -ne 0 ] && ! sudo -n true 2>/dev/null; then
          echo "STATUS=NO_PRIVS"
          exit 0
        fi

        before_bytes=$(df -B1 -P "$TARGET_MNT" 2>/dev/null | awk 'NR==2 {print $2}' || echo 0)
        echo "BEFORE_BYTES=${before_bytes:-0}"

        # 1. Rescan block devices so kernel detects cloud volume resize
        echo "LOG=Rescanning kernel block devices..."
        for f in /sys/class/block/*/device/rescan; do
          if [ -e "$f" ]; then
            run_priv sh -c "echo 1 > '$f'" 2>/dev/null || true
          fi
        done
        command -v partprobe >/dev/null 2>&1 && run_priv partprobe 2>/dev/null || true
        command -v udevadm >/dev/null 2>&1 && run_priv udevadm settle 2>/dev/null || true

        src=$(findmnt -n -o SOURCE "$TARGET_MNT" 2>/dev/null || df -P "$TARGET_MNT" 2>/dev/null | awk 'NR==2 {print $1}')
        fstype=$(findmnt -n -o FSTYPE "$TARGET_MNT" 2>/dev/null || blkid -o value -s TYPE "$src" 2>/dev/null)
        if [ -z "$src" ]; then
          echo "STATUS=NO_DEVICE"
          exit 0
        fi
        echo "LOG=Target mount: $TARGET_MNT -> device $src (fs: ${fstype:-unknown})"

        grow_partition() {
          local part_dev="$1"
          local pkname=$(lsblk -no PKNAME "$part_dev" 2>/dev/null | head -n 1)
          if [ -z "$pkname" ]; then
            echo "LOG=No parent disk found for $part_dev (skipping partition resize)"
            return 0
          fi
          local disk_dev="/dev/$pkname"
          local base_part=$(basename "$part_dev")
          local part_num=$(cat "/sys/class/block/$base_part/partition" 2>/dev/null || echo "")
          if [ -z "$part_num" ]; then
            part_num=$(echo "$base_part" | sed -E 's/^.*[^0-9]([0-9]+)$/\\1/')
          fi
          if [ -z "$part_num" ]; then
            echo "LOG=Could not determine partition number for $part_dev"
            return 0
          fi

          if ! command -v growpart >/dev/null 2>&1; then
            echo "LOG=Installing growpart utility..."
            if command -v apt-get >/dev/null 2>&1; then
              DEBIAN_FRONTEND=noninteractive run_priv apt-get update -qq 2>/dev/null || true
              DEBIAN_FRONTEND=noninteractive run_priv apt-get install -y -qq cloud-guest-utils 2>/dev/null || true
            elif command -v dnf >/dev/null 2>&1; then
              run_priv dnf install -y -q cloud-utils-growpart 2>/dev/null || true
            elif command -v yum >/dev/null 2>&1; then
              run_priv yum install -y -q cloud-utils-growpart 2>/dev/null || true
            fi
          fi

          if command -v growpart >/dev/null 2>&1; then
            gp_out=$(run_priv growpart "$disk_dev" "$part_num" 2>&1)
            gp_rc=$?
            if [ $gp_rc -eq 0 ]; then
              echo "LOG=growpart $disk_dev $part_num -> $gp_out"
            elif echo "$gp_out" | grep -qi "NOCHANGE"; then
              echo "LOG=Partition $part_dev is already at maximum size"
            else
              echo "LOG=growpart notice: $gp_out"
            fi
          elif command -v parted >/dev/null 2>&1; then
            echo "LOG=Using parted fallback on $disk_dev partition $part_num..."
            pt_out=$(run_priv parted -s "$disk_dev" resizepart "$part_num" 100% 2>&1)
            echo "LOG=parted: ${pt_out:-done}"
          else
            echo "LOG=Neither growpart nor parted available; skipping partition step"
          fi

          command -v partprobe >/dev/null 2>&1 && run_priv partprobe "$disk_dev" 2>/dev/null || true
          command -v udevadm >/dev/null 2>&1 && run_priv udevadm settle 2>/dev/null || true
        }

        devtype=$(lsblk -no TYPE "$src" 2>/dev/null | head -n 1)
        if [ "$devtype" = "lvm" ]; then
          echo "LOG=Detected LVM volume ($src)"
          vg=$(lvs --noheadings -o vg_name "$src" 2>/dev/null | tr -d ' ' | head -n 1)
          if [ -n "$vg" ]; then
            for pv in $(pvs --noheadings -o pv_name -S "vg_name=$vg" 2>/dev/null); do
              pv_type=$(lsblk -no TYPE "$pv" 2>/dev/null | head -n 1)
              if [ "$pv_type" = "part" ]; then
                grow_partition "$pv"
              fi
              pv_out=$(run_priv pvresize "$pv" 2>&1)
              echo "LOG=pvresize $pv: $pv_out"
            done
          fi
          lv_out=$(run_priv lvextend -l +100%FREE "$src" 2>&1)
          echo "LOG=lvextend: ${lv_out:-completed}"
        elif [ "$devtype" = "part" ]; then
          grow_partition "$src"
        else
          echo "LOG=Device type is '${devtype:-disk}', proceeding directly to filesystem resize"
        fi

        # 4. Resize filesystem online
        fs_rc=0
        case "$fstype" in
          ext2|ext3|ext4)
            fs_out=$(run_priv resize2fs "$src" 2>&1)
            fs_rc=$?
            echo "LOG=resize2fs $src -> $fs_out"
            ;;
          xfs)
            fs_out=$(run_priv xfs_growfs "$TARGET_MNT" 2>&1)
            fs_rc=$?
            echo "LOG=xfs_growfs $TARGET_MNT -> $fs_out"
            ;;
          btrfs)
            fs_out=$(run_priv btrfs filesystem resize max "$TARGET_MNT" 2>&1)
            fs_rc=$?
            echo "LOG=btrfs filesystem resize max $TARGET_MNT -> $fs_out"
            ;;
          *)
            echo "STATUS=UNSUPPORTED_FS"
            echo "ERR=Unsupported filesystem type: $fstype"
            exit 0
            ;;
        esac

        after_bytes=$(df -B1 -P "$TARGET_MNT" 2>/dev/null | awk 'NR==2 {print $2}' || echo 0)
        echo "AFTER_BYTES=${after_bytes:-0}"

        if [ $fs_rc -ne 0 ]; then
          echo "STATUS=FS_FAILED"
          echo "ERR=$fs_out"
          exit 0
        fi
        echo "STATUS=OK"
        """

        let res = await execAllowFail(script, timeout: 120)
        var status = "UNKNOWN"
        var errDetail = ""
        var beforeBytes: Int64 = 0
        var afterBytes: Int64 = 0
        var logs: [String] = []

        for rawLine in res.stdout.split(separator: "\n") {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("STATUS=") { status = String(line.dropFirst(7)) }
            else if line.hasPrefix("ERR=") { errDetail = String(line.dropFirst(4)) }
            else if line.hasPrefix("BEFORE_BYTES=") { beforeBytes = Int64(line.dropFirst(13)) ?? 0 }
            else if line.hasPrefix("AFTER_BYTES=") { afterBytes = Int64(line.dropFirst(12)) ?? 0 }
            else if line.hasPrefix("LOG=") { logs.append(String(line.dropFirst(4))) }
        }

        switch status {
        case "OK":
            let gained = max(0, afterBytes - beforeBytes)
            let msg: String
            if gained > 1_048_576 {
                msg = "Expanded \(targetMount) from \(Formatters.bytes(beforeBytes)) to \(Formatters.bytes(afterBytes)) (+\(Formatters.bytes(gained)))."
            } else {
                msg = "Storage \(targetMount) (\(Formatters.bytes(afterBytes))) is already using all available disk space."
            }
            return StorageExpandResult(
                success: true,
                message: msg,
                beforeBytes: beforeBytes,
                afterBytes: afterBytes,
                logs: logs
            )
        case "NO_PRIVS":
            throw RemoteError.failed("Root or sudo privileges are required to expand disk partitions and filesystems.")
        case "NO_DEVICE":
            throw RemoteError.failed("Could not detect underlying block device for \(targetMount).")
        case "UNSUPPORTED_FS", "FS_FAILED":
            throw RemoteError.failed("Filesystem expansion failed: \(errDetail.isEmpty ? res.stderr : errDetail)")
        default:
            let msg = [res.stderr, res.stdout].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            throw RemoteError.failed(msg.isEmpty ? "Unexpected error expanding storage." : msg)
        }
    }
}





private extension String {
    mutating func appendBash(_ chunk: String) {
        if !isEmpty && !hasSuffix("\n") {
            append("\n")
        }
        append(chunk)
        if !hasSuffix("\n") {
            append("\n")
        }
    }
}
