import Foundation

extension SSHSession {
    func listFiles(path: String) async throws -> [RemoteFile] {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        python3 - '\(safe)' << 'PY'
        import os, sys, json, stat
        path = sys.argv[1]
        if not os.path.isdir(path):
            print(json.dumps({"error": "Not a directory"}))
            sys.exit(1)
        entries = []
        try:
            names = os.listdir(path)
        except Exception as e:
            print(json.dumps({"error": str(e)}))
            sys.exit(1)
        for name in names:
            p = os.path.join(path, name)
            try:
                st = os.lstat(p)
            except Exception:
                continue
            is_link = stat.S_ISLNK(st.st_mode)
            is_dir = stat.S_ISDIR(st.st_mode)
            link = ""
            if is_link:
                try:
                    link = os.readlink(p)
                except Exception:
                    link = ""
                try:
                    is_dir = stat.S_ISDIR(os.stat(p).st_mode)
                except Exception:
                    is_dir = False
            entries.append({
                "name": name,
                "path": p,
                "dir": is_dir,
                "link": link,
                "size": st.st_size,
                "mtime": int(st.st_mtime),
                "mode": oct(st.st_mode)[-3:]
            })
        entries.sort(key=lambda e: (not e["dir"], e["name"].lower()))
        print(json.dumps(entries))
        PY
        """
        let result = await execAllowFail(script, timeout: 20)
        let raw = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? String {
            throw RemoteError.failed(err)
        }
        guard let start = raw.firstIndex(of: "["),
              let data = String(raw[start...]).data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw RemoteError.parse(result.stderr.isEmpty ? "Could not list directory" : result.stderr)
        }
        return arr.map { row in
            let mtime = (row["mtime"] as? Int) ?? Int(String(describing: row["mtime"] ?? "0")) ?? 0
            let sizeVal = row["size"]
            let size: Int64
            if let n = sizeVal as? Int { size = Int64(n) }
            else if let n = sizeVal as? Int64 { size = n }
            else { size = Int64(String(describing: sizeVal ?? "0")) ?? 0 }
            return RemoteFile(
                name: String(describing: row["name"] ?? ""),
                path: String(describing: row["path"] ?? ""),
                isDirectory: (row["dir"] as? Bool) ?? false,
                size: size,
                modified: mtime > 0 ? Date(timeIntervalSince1970: TimeInterval(mtime)) : nil,
                mode: String(describing: row["mode"] ?? ""),
                linkTarget: String(describing: row["link"] ?? "")
            )
        }
    }

    func downloadFile(remote: String, local: URL) async throws {
        do {
            try await scpDownload(remotePath: remote, local: local)
            return
        } catch { /* permission or scp unavailable — fall back */ }
        let safe = remote.replacingOccurrences(of: "'", with: "'\\''")
        try await execToFile("cat -- '\(safe)'", local: local, timeout: 180)
    }

    func uploadFile(local: URL, remote: String) async throws {
        do {
            try await scpUpload(local: local, remotePath: remote)
            return
        } catch { /* fall back */ }
        let data = try Data(contentsOf: local)
        if data.count > 25_000_000 {
            throw RemoteError.failed("File is too large to upload without scp access (\(Formatters.bytes(Int64(data.count))))")
        }
        let b64 = data.base64EncodedString()
        let safe = remote.replacingOccurrences(of: "'", with: "'\\''")
        let script = "echo \(b64) | base64 -d > '\(safe)'"
        let result = await execAllowFail(script, timeout: 180)
        if result.status != 0 {
            throw RemoteError.failed([result.stderr, result.stdout].joined(separator: "\n"))
        }
    }

    func copyFile(from: String, to: String) async throws {
        try await runPathOp("cp -a", from: from, to: to)
    }

    func moveFile(from: String, to: String) async throws {
        try await runPathOp("mv", from: from, to: to)
    }

    func makeDirectory(path: String) async throws {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let result = await execAllowFail("mkdir -p '\(safe)'", timeout: 15)
        if result.status != 0 {
            throw RemoteError.failed(result.stderr.isEmpty ? "mkdir failed" : result.stderr)
        }
    }

    func removeFile(path: String) async throws {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let result = await execAllowFail("rm -rf -- '\(safe)'", timeout: 30)
        if result.status != 0 {
            throw RemoteError.failed(result.stderr.isEmpty ? "delete failed" : result.stderr)
        }
    }

    func renameFile(from: String, to: String) async throws {
        try await moveFile(from: from, to: to)
    }

    func readTextFile(path: String) async throws -> String {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let script = "cat -- '\(safe)'"
        let result = await execAllowFail(script, timeout: 30)
        if result.status != 0 {
            throw RemoteError.failed(result.stderr.isEmpty ? "Failed to read file" : result.stderr)
        }
        return result.stdout
    }

    func writeTextFile(path: String, content: String, createBackup: Bool = false) async throws {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        if createBackup {
            let backupPath = "\(path).bak"
            let safeBackup = backupPath.replacingOccurrences(of: "'", with: "'\\''")
            _ = await execAllowFail("cp -a -- '\(safe)' '\(safeBackup)'", timeout: 15)
        }
        let b64 = Data(content.utf8).base64EncodedString()
        let script = "echo '\(b64)' | base64 -d > '\(safe)'"
        let result = await execAllowFail(script, timeout: 60)
        if result.status != 0 {
            throw RemoteError.failed(result.stderr.isEmpty ? "Failed to write file" : result.stderr)
        }
    }

    func changePermissions(path: String, mode: String, recursive: Bool = false) async throws {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let recFlag = recursive ? "-R " : ""
        let cmd = "chmod \(recFlag)\(mode) -- '\(safe)'"
        let result = await execAllowFail(cmd, timeout: 30)
        if result.status != 0 {
            throw RemoteError.failed(result.stderr.isEmpty ? "chmod failed" : result.stderr)
        }
    }

    func changeOwnership(path: String, ownerGroup: String, recursive: Bool = false) async throws {
        let safe = path.replacingOccurrences(of: "'", with: "'\\''")
        let recFlag = recursive ? "-R " : ""
        let safeOg = ownerGroup.replacingOccurrences(of: "'", with: "'\\''")
        let cmd = "chown \(recFlag)'\(safeOg)' -- '\(safe)'"
        let result = await execAllowFail(cmd, timeout: 30)
        if result.status != 0 {
            throw RemoteError.failed(result.stderr.isEmpty ? "chown failed" : result.stderr)
        }
    }

    private func runPathOp(_ cmd: String, from: String, to: String) async throws {
        let a = from.replacingOccurrences(of: "'", with: "'\\''")
        let b = to.replacingOccurrences(of: "'", with: "'\\''")
        let result = await execAllowFail("\(cmd) -- '\(a)' '\(b)'", timeout: 60)
        if result.status != 0 {
            throw RemoteError.failed(result.stderr.isEmpty ? "\(cmd) failed" : result.stderr)
        }
    }
}

