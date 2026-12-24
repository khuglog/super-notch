// Super Notch — Đồng bộ ghi chú hai chiều với Apple Notes + giao diện Sửa / Xoá trên Tai thỏ & Bảng lớn.

import Cocoa
import SwiftUI

// MARK: - Dữ liệu ghi chú

struct NoteItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    /// Định danh duy nhất trong Apple Notes (`x-coredata://.../ICNote/p...`). `nil` nếu chưa đồng bộ được.
    var appleNoteID: String? = nil
    var text: String
    var date: Date
    var savedToNotes: Bool
    var folderName: String? = nil
    var isLocked: Bool = false
    var hasAttachments: Bool = false
    /// Bản sửa của người dùng chưa ghi được vào Apple Notes. Khi bật, đồng bộ luôn giữ nguyên chữ trong app và thử ghi lại.
    var pendingUpdate: Bool = false
    /// Chữ và giờ sửa của bản trên Apple Notes lúc người dùng bắt đầu sửa; dùng để phát hiện bản kia đã bị đổi.
    var pendingBaseText: String? = nil
    var pendingBaseMs: Double? = nil
    /// Ghi chú có định dạng (danh sách, ảnh, liên kết…) nên chỉ xem. Không lưu xuống đĩa, kiểm tra lại khi mở.
    var isRich: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, appleNoteID, text, date, savedToNotes, folderName, isLocked, hasAttachments
        case pendingUpdate, pendingBaseText, pendingBaseMs
    }

    init(
        id: UUID = UUID(),
        appleNoteID: String? = nil,
        text: String,
        date: Date,
        savedToNotes: Bool,
        folderName: String? = nil,
        isLocked: Bool = false,
        hasAttachments: Bool = false,
        pendingUpdate: Bool = false,
        pendingBaseText: String? = nil,
        pendingBaseMs: Double? = nil,
        isRich: Bool = false
    ) {
        self.id = id
        self.appleNoteID = appleNoteID
        self.text = text
        self.date = date
        self.savedToNotes = savedToNotes
        self.folderName = folderName
        self.isLocked = isLocked
        self.hasAttachments = hasAttachments
        self.pendingUpdate = pendingUpdate
        self.pendingBaseText = pendingBaseText
        self.pendingBaseMs = pendingBaseMs
        self.isRich = isRich
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        appleNoteID = try c.decodeIfPresent(String.self, forKey: .appleNoteID)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        savedToNotes = try c.decodeIfPresent(Bool.self, forKey: .savedToNotes) ?? false
        folderName = try c.decodeIfPresent(String.self, forKey: .folderName)
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        hasAttachments = try c.decodeIfPresent(Bool.self, forKey: .hasAttachments) ?? false
        pendingUpdate = try c.decodeIfPresent(Bool.self, forKey: .pendingUpdate) ?? false
        pendingBaseText = try c.decodeIfPresent(String.self, forKey: .pendingBaseText)
        pendingBaseMs = try c.decodeIfPresent(Double.self, forKey: .pendingBaseMs)
    }

    /// Dòng tiêu đề (dòng đầu tiên không rỗng) để hiển thị trong danh sách Gần đây.
    var titleLine: String {
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if isLocked { return L("Ghi chú được khoá", "Locked Note") }
        if hasAttachments { return L("Ghi chú có tệp đính kèm", "Note with Attachments") }
        return L("Ghi chú trống", "Empty Note")
    }

    /// Dòng mô tả ngắn phía sau tiêu đề (dùng trong Bảng lớn).
    var previewLine: String? {
        var foundTitle = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if !foundTitle {
                foundTitle = true
                continue
            }
            return trimmed
        }
        return nil
    }

    /// Chỉ sửa trực tiếp bằng văn bản thuần khi ghi chú không bị khoá, không có ảnh/tệp đính kèm và không có định dạng.
    var canEditInline: Bool {
        !isLocked && !hasAttachments && !isRich
    }

    /// Đã khớp với Apple Notes (không còn bản sửa nào đang chờ ghi).
    var isInSync: Bool {
        savedToNotes && !pendingUpdate
    }

    /// Mốc giờ sửa (ms) làm tròn, dùng để so với giờ sửa trong Apple Notes.
    var dateMs: Double {
        (date.timeIntervalSince1970 * 1000).rounded()
    }
}

// MARK: - Chạy tiến trình có giới hạn thời gian

struct ProcessOutput {
    var stdout: Data
    var stderr: Data
    var status: Int32
    var timedOut: Bool

    var stdoutString: String { String(data: stdout, encoding: .utf8) ?? "" }
    var stderrString: String { String(data: stderr, encoding: .utf8) ?? "" }
}

/// Gom dữ liệu của một đường ống ngay khi nó đến, để tiến trình con không bao giờ bị kẹt vì đường ống đầy.
final class PipeCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let eof = DispatchSemaphore(value: 0)

    func attach(_ handle: FileHandle) {
        handle.readabilityHandler = { [self] h in
            let chunk = h.availableData
            if chunk.isEmpty {
                h.readabilityHandler = nil
                eof.signal()
            } else {
                lock.lock()
                data.append(chunk)
                lock.unlock()
            }
        }
    }

    /// Chờ đến khi đường ống đóng (hết dữ liệu) hoặc quá hạn. Trả về `true` nếu đã đọc hết.
    func waitForEOF(until deadline: DispatchTime) -> Bool {
        eof.wait(timeout: deadline) == .success
    }

    func detach(_ handle: FileHandle) {
        handle.readabilityHandler = nil
    }

    func snapshot() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

enum NotesProcessRunner {
    /// Chạy một chương trình, đọc stdout và stderr đồng thời, tắt hẳn nếu quá `timeout` giây.
    /// Chặn luồng đang gọi: chỉ gọi từ hàng đợi nền, không gọi từ luồng chính.
    nonisolated static func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        drainGrace: TimeInterval = 1.0
    ) throws -> ProcessOutput {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = FileHandle.nullDevice

        let out = PipeCollector()
        let err = PipeCollector()
        out.attach(outPipe.fileHandleForReading)
        err.attach(errPipe.fileHandleForReading)

        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do {
            try p.run()
        } catch {
            out.detach(outPipe.fileHandleForReading)
            err.detach(errPipe.fileHandleForReading)
            throw error
        }
        // Bản sao đầu ghi của app phải đóng thì đầu đọc mới thấy hết dữ liệu.
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()

        var timedOut = false
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            p.terminate()
            if exited.wait(timeout: .now() + 2) == .timedOut {
                kill(p.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 2)
            }
        }

        // Tiến trình cháu có thể còn giữ đường ống: chỉ chờ thêm một lúc ngắn rồi lấy phần đã đọc được.
        let deadline = DispatchTime.now() + drainGrace
        _ = out.waitForEOF(until: deadline)
        _ = err.waitForEOF(until: deadline)
        out.detach(outPipe.fileHandleForReading)
        err.detach(errPipe.fileHandleForReading)
        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()

        return ProcessOutput(
            stdout: out.snapshot(),
            stderr: err.snapshot(),
            status: p.isRunning ? -1 : p.terminationStatus,
            timedOut: timedOut
        )
    }
}

// MARK: - Cầu nối JXA hai chiều với Apple Notes

enum NotesBridgeError: Error {
    case permissionDenied
    case hasAttachments
    case locked
    /// Ghi chú trên Apple Notes có định dạng; bản trên Apple Notes không bị đụng tới.
    case richNote(RemoteAppleNote?)
    /// Ghi chú trên Apple Notes đã bị sửa sau lúc người dùng bắt đầu sửa; bản trên Apple Notes không bị đụng tới.
    case conflict(RemoteAppleNote?)
    case timedOut
    case scriptFailed(String)
}

struct RemoteAppleNote: Sendable {
    let appleID: String
    let text: String
    let modifiedDate: Date
    let folderName: String
    let isLocked: Bool
    let hasAttachments: Bool

    var modifiedMs: Double { (modifiedDate.timeIntervalSince1970 * 1000).rounded() }
}

struct RemoteNotesSnapshot: Sendable {
    let folders: [String]
    let notes: [RemoteAppleNote]
}

/// Bản đã biết của một ghi chú: Apple Notes chỉ cần gửi lại chữ nếu giờ sửa khác.
struct KnownRemoteNote: Sendable, Equatable {
    let modifiedMs: Double
    let text: String
    let hasAttachments: Bool
}

struct NotesUpdateRequest: Sendable {
    var noteID: String?
    var text: String
    var folderName: String
    /// Giờ sửa (ms) và chữ của bản trên Apple Notes lúc người dùng bắt đầu sửa.
    var expectedMs: Double?
    var expectedText: String?
}

struct NoteInspection: Sendable {
    var exists: Bool
    var locked: Bool
    var rich: Bool
    var modifiedMs: Double
}

/// Các thao tác với Apple Notes dưới dạng đóng gói để kiểm thử được mà không đụng tới Notes thật.
struct NotesBridgeClient: Sendable {
    var fetch: @Sendable (_ folderScope: String, _ known: [String: KnownRemoteNote]) async throws -> RemoteNotesSnapshot
    var create: @Sendable (_ text: String, _ folderName: String) async throws -> RemoteAppleNote
    var update: @Sendable (_ request: NotesUpdateRequest) async throws -> RemoteAppleNote
    var delete: @Sendable (_ noteID: String) async throws -> Void
    var inspect: @Sendable (_ noteID: String) async throws -> NoteInspection
    var openInNotes: @Sendable (_ noteID: String) async throws -> Void

    static let live = NotesBridgeClient(
        fetch: { scope, known in try await NotesAppleBridge.fetch(folderScope: scope, known: known) },
        create: { text, folder in try await NotesAppleBridge.create(text: text, folderName: folder) },
        update: { request in try await NotesAppleBridge.update(request) },
        delete: { id in try await NotesAppleBridge.delete(noteID: id) },
        inspect: { id in try await NotesAppleBridge.inspect(noteID: id) },
        openInNotes: { id in try await NotesAppleBridge.openInNotes(noteID: id) }
    )
}

enum NotesAppleBridge {
    static let bundleID = "com.apple.Notes"
    static let defaultFolderName = "Super Notch"
    static let allFoldersToken = "__ALL__"

    /// Ghi (tạo / sửa / xoá) và đọc chạy ở hai hàng đợi riêng: một lượt đọc chậm không chặn việc lưu của người dùng.
    private static let writeQueue = DispatchQueue(label: "com.hungnguyen719.supernotch.notes-sync", qos: .userInitiated)
    private static let fetchQueue = DispatchQueue(label: "com.hungnguyen719.supernotch.notes-fetch", qos: .utility)

    static var isNotesRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    static var isNotesFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
    }

    /// Kiểm tra quyền Tự động hoá cho Notes mà KHÔNG bật hộp thoại hỏi người dùng.
    /// Trả về `nil` nếu Notes chưa chạy (`procNotFound` -600) hoặc chưa từng hỏi (`-1744`).
    nonisolated static func silentAutomationAuthorized() -> Bool? {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else { return nil }
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let ptr = target.aeDesc else { return nil }
        let status = AEDeterminePermissionToAutomateTarget(ptr, AEEventClass(typeWildCard), AEEventID(typeWildCard), false)
        if status == noErr { return true }
        if status == -1743 { return false }
        return nil
    }

    static func textToAppleNotesHTML(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        var parts: [String] = []
        parts.reserveCapacity(lines.count)
        for (idx, rawLine) in lines.enumerated() {
            let line = String(rawLine)
            if line.isEmpty {
                parts.append("<div><br></div>")
            } else {
                let escaped = escapeHTML(line)
                if idx == 0 {
                    parts.append("<h1>\(escaped)</h1>")
                } else {
                    parts.append("<div>\(escaped)</div>")
                }
            }
        }
        return parts.joined()
    }

    static func normalizePlaintext(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        while s.hasSuffix("\n") {
            s.removeLast()
        }
        return s
    }

    private static func escapeHTML(_ s: String) -> String {
        var out = s
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\t", with: "&nbsp;&nbsp;&nbsp;&nbsp;")
        while out.contains("  ") {
            out = out.replacingOccurrences(of: "  ", with: "&nbsp; ")
        }
        if out.hasPrefix(" ") {
            out = "&nbsp;" + out.dropFirst()
        }
        return out
    }

    nonisolated static let trashFolderHelperJS = """
    const TRASH_NAMES = new Set([
      "recently deleted",
      "đã xoá gần đây",
      "đã xóa gần đây",
      "zuletzt gelöscht",
      "suppressions récentes",
      "eliminado recientemente",
      "eliminados recientemente",
      "eliminati di recente",
      "apagados recentemente",
      "最近削除した項目",
      "최근 삭제된 항목",
      "最近删除",
      "最近刪除"
    ]);
    function isTrashName(name) {
      if (!name) return false;
      return TRASH_NAMES.has(String(name).trim().toLowerCase());
    }
    function readJSONArg(path) {
      ObjC.import("Foundation");
      const str = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null);
      if (!str || str.isNil()) throw new Error("Cannot read payload file");
      return JSON.parse(ObjC.unwrap(str));
    }
    function collectFolders(container, out) {
      let list = [];
      try { list = container.folders(); } catch (e) { return; }
      for (const f of list) {
        let fname = "";
        try { fname = String(f.name()); } catch (e) { continue; }
        if (isTrashName(fname)) continue;
        out.push({ folder: f, name: fname });
        collectFolders(f, out);
      }
    }
    function findOrCreateFolder(Notes, folderName) {
      const defAcc = Notes.defaultAccount();
      const all = [];
      collectFolders(defAcc, all);
      for (const entry of all) {
        if (entry.name === folderName) return entry.folder;
      }
      const created = Notes.Folder({ name: folderName });
      defAcc.folders.push(created);
      const after = [];
      collectFolders(defAcc, after);
      for (const entry of after) {
        if (entry.name === folderName) return entry.folder;
      }
      return defAcc.defaultFolder();
    }
    """

    // MARK: Kiểm tra ghi chú có định dạng

    /// Hàm JS thuần (không đụng tới Notes) để chạy riêng được: `true` nếu phần thân ghi chú có định dạng
    /// mà việc ghi đè bằng văn bản thuần sẽ làm mất (danh sách, bảng, liên kết, ảnh, chữ đậm giữa bài…).
    /// Khối đầu tiên (tiêu đề) được bỏ qua: tiêu đề in đậm hay cỡ lớn vẫn coi là ghi chú thuần.
    nonisolated static let richBodyHelperJS = #"""
    function isRichBody(html) {
      var s = String(html == null ? "" : html);
      s = s.replace(/<!--[\s\S]*?-->/g, "")
           .replace(/<![a-zA-Z][^>]*>/g, "")
           .replace(/<head[\s>][\s\S]*?<\/head>/gi, "")
           .replace(/<style[\s>][\s\S]*?<\/style>/gi, "")
           .replace(/<script[\s>][\s\S]*?<\/script>/gi, "");
      var WRAP = { html: 1, body: 1, head: 1, meta: 1, title: 1 };
      var BOUNDARY = { div: 1, p: 1, h1: 1, br: 1 };
      var TITLE_INLINE = { b: 1, strong: 1, i: 1, em: 1, u: 1, s: 1, strike: 1, del: 1, a: 1, font: 1, span: 1, code: 1 };
      var re = /<(\/?)([a-zA-Z][a-zA-Z0-9:-]*)([^>]*)>/g;
      var toks = [];
      var m;
      while ((m = re.exec(s)) !== null) {
        toks.push({ close: m[1] === "/", name: m[2].toLowerCase(), attrs: m[3], start: m.index, end: m.index + m[0].length });
      }
      var i = 0;
      while (i < toks.length && WRAP[toks[i].name]) i++;
      var lead = s.slice(i > 0 ? toks[i - 1].end : 0, i < toks.length ? toks[i].start : s.length).replace(/&nbsp;|\s/g, "");
      var titleFrom = i;
      var titleTo = i;
      if (i < toks.length) {
        var first = toks[i];
        if (lead.length > 0 || (!first.close && TITLE_INLINE[first.name])) {
          // Dòng đầu là chữ trần hoặc chữ có kiểu: kéo dài tới chỗ xuống dòng hoặc khối kế tiếp.
          var j = i;
          while (j < toks.length && !BOUNDARY[toks[j].name]) j++;
          titleTo = j;
        } else if (!first.close && (first.name === "div" || first.name === "p" || first.name === "h1")) {
          var depth = 0;
          var k = i;
          for (; k < toks.length; k++) {
            if (toks[k].name !== first.name) continue;
            depth += toks[k].close ? -1 : 1;
            if (depth === 0) break;
          }
          titleTo = k < toks.length ? k + 1 : i + 1;
        }
      }
      for (var n = 0; n < toks.length; n++) {
        var t = toks[n];
        var name = t.name;
        if (WRAP[name] || BOUNDARY[name]) continue;
        if (n >= titleFrom && n < titleTo && TITLE_INLINE[name]) continue;
        if (name === "span") {
          if (/\bstyle\s*=/i.test(t.attrs)) return true;
          continue;
        }
        return true;
      }
      return false;
    }
    function normPlain(s) {
      return String(s == null ? "" : s).replace(/\r\n/g, "\n").replace(/\r/g, "\n").replace(/\n+$/, "");
    }
    """#

    // MARK: Kịch bản JXA (chỉ dựng chuỗi, không chạy ở đây)

    nonisolated static let fetchTimeout: TimeInterval = 60
    nonisolated static let writeTimeout: TimeInterval = 20
    /// Số ghi chú đổi tối đa trong một thư mục để đọc từng ghi chú một; nhiều hơn thì đọc cả thư mục một lượt.
    nonisolated static let perNoteReadLimit = 25

    /// Chỉ gửi chữ của ghi chú mới hoặc đã đổi giờ sửa; ghi chú chưa đổi chỉ gửi lại siêu dữ liệu.
    nonisolated static var fetchScript: String {
        #"""
        \#(trashFolderHelperJS)
        function run(argv) {
          const input = readJSONArg(argv[0]);
          const known = input.known || {};
          const Notes = Application("Notes");
          const orderedAccounts = [];
          let defAccId = null;
          try {
            const defAcc = Notes.defaultAccount();
            defAccId = defAcc.id();
            orderedAccounts.push(defAcc);
          } catch (e) {}
          try {
            for (const acc of Notes.accounts()) {
              if (acc.id() !== defAccId) orderedAccounts.push(acc);
            }
          } catch (e) {}

          const folderNames = [];
          const folderNameSet = new Set();
          const resultNotes = [];
          const seenNoteIds = new Set();
          const wantAll = input.folderScope === input.allToken;

          for (const acc of orderedAccounts) {
            const entries = [];
            collectFolders(acc, entries);
            for (const entry of entries) {
              if (!folderNameSet.has(entry.name)) {
                folderNameSet.add(entry.name);
                folderNames.push(entry.name);
              }
              if (!wantAll && entry.name !== input.folderScope) continue;
              const f = entry.folder;
              let ids = [];
              try { ids = f.notes.id(); } catch (e) { continue; }
              if (!ids || ids.length === 0) continue;
              let names = [];
              let mods = [];
              let locks = [];
              try { names = f.notes.name(); } catch (e) {}
              try { mods = f.notes.modificationDate(); } catch (e) {}
              try { locks = f.notes.passwordProtected(); } catch (e) {}

              const rows = [];
              const toRead = [];
              for (let i = 0; i < ids.length; i++) {
                const nid = String(ids[i] || "");
                if (!nid || seenNoteIds.has(nid)) continue;
                seenNoteIds.add(nid);
                const locked = Boolean(locks[i]);
                let modMs = Date.now();
                try {
                  if (mods[i] && typeof mods[i].getTime === "function") modMs = mods[i].getTime();
                } catch (e) {}
                const row = { id: nid, modifiedMs: modMs, folderName: entry.name, isLocked: locked };
                const knownMs = known[nid];
                if (locked) {
                  row.text = String(names[i] || "");
                  row.hasAttachments = false;
                } else if (typeof knownMs === "number" && Math.abs(knownMs - modMs) < 1) {
                  row.unchanged = true;
                } else {
                  toRead.push({ row: row, i: i });
                }
                rows.push(row);
              }

              if (toRead.length > 0) {
                let plains = null;
                let attLists = null;
                if (toRead.length > \#(perNoteReadLimit)) {
                  try { plains = f.notes.plaintext(); } catch (e) { plains = null; }
                  try { attLists = f.notes.attachments.id(); } catch (e) { attLists = null; }
                }
                for (const item of toRead) {
                  let plain = null;
                  let attCount = 0;
                  if (plains && typeof plains[item.i] === "string") {
                    plain = plains[item.i];
                    if (attLists && Array.isArray(attLists[item.i])) attCount = attLists[item.i].length;
                  } else {
                    try {
                      const one = f.notes.byId(item.row.id);
                      plain = one.plaintext();
                      try { attCount = one.attachments.id().length; } catch (e) {}
                    } catch (e) { plain = null; }
                  }
                  if (typeof plain !== "string") { item.row.skip = true; continue; }
                  item.row.text = plain;
                  item.row.hasAttachments = attCount > 0 || plain.indexOf("￼") !== -1;
                }
              }
              for (const row of rows) {
                if (!row.skip) resultNotes.push(row);
              }
            }
          }
          resultNotes.sort((a, b) => b.modifiedMs - a.modifiedMs);
          return JSON.stringify({ folders: folderNames, notes: resultNotes });
        }
        """#
    }

    /// Ghi vào ghi chú có sẵn chỉ khi nó vẫn là chữ thuần và chưa bị ai sửa; không thì trả mã `rich` / `conflict`.
    nonisolated static var updateScript: String {
        #"""
        \#(trashFolderHelperJS)
        \#(richBodyHelperJS)
        function run(argv) {
          const input = readJSONArg(argv[0]);
          const Notes = Application("Notes");
          let target = null;
          let targetPlain = "";
          if (input.noteID) {
            const candidate = Notes.notes.byId(input.noteID);
            let exists = false;
            try { exists = candidate.exists(); } catch (e) {}
            if (exists) {
              let containerName = "";
              try { containerName = String(candidate.container().name()); } catch (e) {}
              if (!isTrashName(containerName)) {
                if (candidate.passwordProtected()) {
                  return JSON.stringify({ error: "locked" });
                }
                let attCount = 0;
                try { attCount = candidate.attachments().length; } catch (e) {}
                let existingPlain = "";
                try { existingPlain = String(candidate.plaintext() || ""); } catch (e) {}
                let existingMs = 0;
                try { existingMs = candidate.modificationDate().getTime(); } catch (e) {}
                const refuse = function (code) {
                  return JSON.stringify({ error: code, text: existingPlain, modifiedMs: existingMs, folderName: containerName });
                };
                if (attCount > 0 || existingPlain.indexOf("￼") !== -1) {
                  return refuse("has_attachments");
                }
                let existingBody = "";
                try { existingBody = String(candidate.body() || ""); } catch (e) {}
                if (isRichBody(existingBody)) {
                  return refuse("rich");
                }
                if (typeof input.expectedMs === "number" && existingMs > input.expectedMs + 1 &&
                    normPlain(existingPlain) !== normPlain(input.expectedText)) {
                  return refuse("conflict");
                }
                target = candidate;
                targetPlain = existingPlain;
              }
            }
          }
          if (target) {
            if (normPlain(targetPlain) !== normPlain(input.text)) {
              target.body = input.html;
            }
          } else {
            const folder = findOrCreateFolder(Notes, input.folderName);
            let beforeIds = new Set();
            try { beforeIds = new Set(folder.notes.id()); } catch (e) {}
            const newNote = Notes.Note({ body: input.html });
            folder.notes.push(newNote);
            const after = folder.notes();
            for (const item of after) {
              if (!beforeIds.has(item.id())) { target = item; break; }
            }
          }
          if (!target) throw new Error("Failed to update note");
          let modMs = Date.now();
          try { modMs = target.modificationDate().getTime(); } catch (e) {}
          let plain = "";
          try { plain = String(target.plaintext() || ""); } catch (e) {}
          let actualFolder = input.folderName;
          try { actualFolder = String(target.container().name()); } catch (e) {}
          return JSON.stringify({
            id: String(target.id()),
            text: plain,
            modifiedMs: modMs,
            folderName: actualFolder
          });
        }
        """#
    }

    /// Chỉ đọc: ghi chú có định dạng không? (đọc phần thân một lần khi người dùng mở ghi chú để sửa)
    nonisolated static var inspectScript: String {
        #"""
        \#(trashFolderHelperJS)
        \#(richBodyHelperJS)
        function run(argv) {
          const input = readJSONArg(argv[0]);
          const Notes = Application("Notes");
          const target = Notes.notes.byId(input.noteID);
          let exists = false;
          try { exists = target.exists(); } catch (e) {}
          if (!exists) return JSON.stringify({ exists: false });
          let locked = false;
          try { locked = Boolean(target.passwordProtected()); } catch (e) {}
          let modMs = Date.now();
          try { modMs = target.modificationDate().getTime(); } catch (e) {}
          if (locked) return JSON.stringify({ exists: true, locked: true, rich: false, modifiedMs: modMs });
          let body = "";
          try { body = String(target.body() || ""); } catch (e) {}
          return JSON.stringify({ exists: true, locked: false, rich: isRichBody(body), modifiedMs: modMs });
        }
        """#
    }

    // MARK: Thao tác

    /// Lấy ghi chú. `known` là các ghi chú đã có chữ trong bộ nhớ (id → giờ sửa); ghi chú chưa đổi không gửi lại chữ.
    static func fetch(folderScope: String, known: [String: KnownRemoteNote] = [:]) async throws -> RemoteNotesSnapshot {
        var knownMs: [String: Double] = [:]
        knownMs.reserveCapacity(known.count)
        for (id, k) in known { knownMs[id] = k.modifiedMs }
        let payload: [String: Any] = [
            "folderScope": folderScope,
            "allToken": allFoldersToken,
            "known": knownMs
        ]
        let raw = try await runJXA(script: fetchScript, payload: payload, timeout: fetchTimeout, queue: fetchQueue)
        return try decodeFetchResponse(raw, known: known)
    }

    nonisolated static func decodeFetchResponse(_ raw: String, known: [String: KnownRemoteNote]) throws -> RemoteNotesSnapshot {
        struct DTO: Decodable {
            struct NoteDTO: Decodable {
                let id: String
                let text: String?
                let modifiedMs: Double
                let folderName: String
                let isLocked: Bool
                let hasAttachments: Bool?
                let unchanged: Bool?
            }
            let folders: [String]
            let notes: [NoteDTO]
        }
        guard let data = raw.data(using: .utf8), let dto = try? JSONDecoder().decode(DTO.self, from: data) else {
            throw NotesBridgeError.scriptFailed("Invalid JSON response")
        }
        var remoteNotes: [RemoteAppleNote] = []
        remoteNotes.reserveCapacity(dto.notes.count)
        for n in dto.notes {
            let text: String
            let hasAtt: Bool
            if n.unchanged == true, !n.isLocked {
                // Chữ chưa đổi: lấy lại từ bộ nhớ. Không có thì không dám đoán.
                guard let k = known[n.id] else {
                    throw NotesBridgeError.scriptFailed("Unexpected unchanged note")
                }
                text = k.text
                hasAtt = k.hasAttachments
            } else {
                let rawText = n.text ?? ""
                text = n.isLocked ? rawText.trimmingCharacters(in: .whitespacesAndNewlines) : normalizePlaintext(rawText)
                hasAtt = n.hasAttachments ?? false
            }
            remoteNotes.append(RemoteAppleNote(
                appleID: n.id,
                text: text,
                modifiedDate: Date(timeIntervalSince1970: n.modifiedMs / 1000.0),
                folderName: n.folderName,
                isLocked: n.isLocked,
                hasAttachments: hasAtt
            ))
        }
        return RemoteNotesSnapshot(folders: dto.folders, notes: remoteNotes)
    }

    static func create(text: String, folderName: String) async throws -> RemoteAppleNote {
        let html = textToAppleNotesHTML(text)
        let payload: [String: Any] = [
            "html": html,
            "folderName": folderName
        ]
        let script = """
        \(trashFolderHelperJS)
        function run(argv) {
          const input = readJSONArg(argv[0]);
          const Notes = Application("Notes");
          const folder = findOrCreateFolder(Notes, input.folderName);
          let beforeIds = new Set();
          try { beforeIds = new Set(folder.notes.id()); } catch (e) {}
          const newNote = Notes.Note({ body: input.html });
          folder.notes.push(newNote);
          let created = null;
          const after = folder.notes();
          for (const item of after) {
            if (!beforeIds.has(item.id())) { created = item; break; }
          }
          if (!created) throw new Error("Failed to locate created note");
          let modMs = Date.now();
          try { modMs = created.modificationDate().getTime(); } catch (e) {}
          let plain = "";
          try { plain = String(created.plaintext() || ""); } catch (e) {}
          let actualFolder = input.folderName;
          try { actualFolder = String(created.container().name()); } catch (e) {}
          return JSON.stringify({
            id: String(created.id()),
            text: plain,
            modifiedMs: modMs,
            folderName: actualFolder
          });
        }
        """
        return try await decodeSingleNote(from: runJXA(script: script, payload: payload))
    }

    static func delete(noteID: String) async throws {
        let payload: [String: Any] = ["noteID": noteID]
        let script = """
        \(trashFolderHelperJS)
        function run(argv) {
          const input = readJSONArg(argv[0]);
          const Notes = Application("Notes");
          const target = Notes.notes.byId(input.noteID);
          let exists = false;
          try { exists = target.exists(); } catch (e) {}
          if (exists) {
            let containerName = "";
            try { containerName = String(target.container().name()); } catch (e) {}
            if (!isTrashName(containerName)) {
              Notes.delete(target);
            }
          }
          return JSON.stringify({ ok: true });
        }
        """
        _ = try await runJXA(script: script, payload: payload)
    }

    static func openInNotes(noteID: String) async throws {
        let payload: [String: Any] = ["noteID": noteID]
        let script = """
        \(trashFolderHelperJS)
        function run(argv) {
          const input = readJSONArg(argv[0]);
          const Notes = Application("Notes");
          const target = Notes.notes.byId(input.noteID);
          let exists = false;
          try { exists = target.exists(); } catch (e) {}
          if (exists) {
            Notes.show(target);
          }
          Notes.activate();
          return JSON.stringify({ ok: exists });
        }
        """
        _ = try await runJXA(script: script, payload: payload)
    }

    static func update(_ request: NotesUpdateRequest) async throws -> RemoteAppleNote {
        var payload: [String: Any] = [
            "noteID": request.noteID ?? "",
            "html": textToAppleNotesHTML(request.text),
            "text": normalizePlaintext(request.text),
            "folderName": request.folderName
        ]
        if let ms = request.expectedMs, let text = request.expectedText {
            payload["expectedMs"] = ms
            payload["expectedText"] = normalizePlaintext(text)
        }
        let raw = try await runJXA(script: updateScript, payload: payload)
        return try decodeUpdateResponse(raw, noteID: request.noteID)
    }

    /// Hỏi Apple Notes một lần xem ghi chú có định dạng không (chỉ đọc).
    static func inspect(noteID: String) async throws -> NoteInspection {
        let raw = try await runJXA(script: inspectScript, payload: ["noteID": noteID])
        struct DTO: Decodable {
            let exists: Bool
            let locked: Bool?
            let rich: Bool?
            let modifiedMs: Double?
        }
        guard let data = raw.data(using: .utf8), let dto = try? JSONDecoder().decode(DTO.self, from: data) else {
            throw NotesBridgeError.scriptFailed("Invalid JSON response")
        }
        return NoteInspection(
            exists: dto.exists,
            locked: dto.locked ?? false,
            rich: dto.rich ?? false,
            modifiedMs: dto.modifiedMs ?? 0
        )
    }

    private static func decodeSingleNote(from raw: String) throws -> RemoteAppleNote {
        try decodeUpdateResponse(raw, noteID: nil)
    }

    /// Đọc kết quả của lệnh tạo / sửa. Mã lỗi `rich` và `conflict` kèm bản hiện có trên Apple Notes (nếu có).
    nonisolated static func decodeUpdateResponse(_ raw: String, noteID: String?) throws -> RemoteAppleNote {
        struct DTO: Decodable {
            let error: String?
            let id: String?
            let text: String?
            let modifiedMs: Double?
            let folderName: String?
        }
        guard let data = raw.data(using: .utf8), let dto = try? JSONDecoder().decode(DTO.self, from: data) else {
            throw NotesBridgeError.scriptFailed("Invalid JSON response")
        }
        func current() -> RemoteAppleNote? {
            guard let text = dto.text, let ms = dto.modifiedMs else { return nil }
            return RemoteAppleNote(
                appleID: noteID ?? "",
                text: normalizePlaintext(text),
                modifiedDate: Date(timeIntervalSince1970: ms / 1000.0),
                folderName: dto.folderName ?? defaultFolderName,
                isLocked: false,
                hasAttachments: false
            )
        }
        switch dto.error {
        case "locked": throw NotesBridgeError.locked
        case "has_attachments": throw NotesBridgeError.hasAttachments
        case "rich": throw NotesBridgeError.richNote(current())
        case "conflict": throw NotesBridgeError.conflict(current())
        default: break
        }
        guard let id = dto.id else {
            throw NotesBridgeError.scriptFailed("Missing note id")
        }
        return RemoteAppleNote(
            appleID: id,
            text: normalizePlaintext(dto.text ?? ""),
            modifiedDate: Date(timeIntervalSince1970: (dto.modifiedMs ?? Date().timeIntervalSince1970 * 1000) / 1000.0),
            folderName: dto.folderName ?? defaultFolderName,
            isLocked: false,
            hasAttachments: false
        )
    }

    private static func runJXA(
        script: String,
        payload: [String: Any],
        timeout: TimeInterval = writeTimeout,
        queue: DispatchQueue = writeQueue
    ) async throws -> String {
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [])
        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                cont.resume(with: Result { try runJXASync(script: script, payload: jsonData, timeout: timeout) })
            }
        }
    }

    /// Chạy `osascript` trên luồng hiện tại (chỉ gọi từ hàng đợi nền). Đọc cả stdout lẫn stderr khi đang chạy
    /// và tắt tiến trình nếu quá `timeout`, nên kết quả lớn hay Notes bị treo cũng không làm app kẹt.
    nonisolated static func runJXASync(script: String, payload: Data, timeout: TimeInterval) throws -> String {
        let tmpDir = FileManager.default.temporaryDirectory
        let token = UUID().uuidString
        let scriptURL = tmpDir.appendingPathComponent("supernotch-notes-\(token).js")
        let payloadURL = tmpDir.appendingPathComponent("supernotch-notes-\(token).json")
        defer {
            try? FileManager.default.removeItem(at: scriptURL)
            try? FileManager.default.removeItem(at: payloadURL)
        }
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try payload.write(to: payloadURL, options: .atomic)
        } catch {
            throw NotesBridgeError.scriptFailed(error.localizedDescription)
        }
        let result: ProcessOutput
        do {
            result = try NotesProcessRunner.run(
                executable: "/usr/bin/osascript",
                arguments: ["-l", "JavaScript", scriptURL.path, payloadURL.path],
                timeout: timeout
            )
        } catch {
            throw NotesBridgeError.scriptFailed(error.localizedDescription)
        }
        return try interpret(result)
    }

    /// Đổi kết quả của tiến trình thành chuỗi trả về hoặc lỗi mà giao diện đã biết cách báo.
    nonisolated static func interpret(_ result: ProcessOutput) throws -> String {
        if result.timedOut { throw NotesBridgeError.timedOut }
        let outStr = result.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        let errStr = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status == 0 { return outStr }
        if errStr.contains("-1743") || errStr.lowercased().contains("not authorized") {
            throw NotesBridgeError.permissionDenied
        }
        throw NotesBridgeError.scriptFailed(errStr.isEmpty ? "exit \(result.status)" : errStr)
    }
}

// MARK: - Trình điều phối đồng bộ ghi chú hai chiều

/// Kết quả ghép danh sách trong app với ảnh chụp từ Apple Notes.
struct NotesReconcileResult {
    var merged: [NoteItem]
    var survivingIDs: Set<UUID>
}

@MainActor
final class NotesSyncManager: ObservableObject {
    static let shared = NotesSyncManager()
    nonisolated static let defaultFolderName = NotesAppleBridge.defaultFolderName
    nonisolated static let allFoldersToken = NotesAppleBridge.allFoldersToken
    /// Số ghi chú đã đồng bộ tối đa giữ lại trên đĩa (ghi chú chưa đồng bộ luôn được giữ hết).
    nonisolated static let persistedSyncedCap = 200
    /// Thời gian cho phép bấm Hoàn tác sau khi xoá.
    nonisolated static let deleteUndoSeconds: TimeInterval = 6
    /// Ghi chú Apple Notes sửa trong khoảng này mới được ghép với ghi chú chưa lưu cùng chữ (xem reconcileNotes).
    nonisolated static let adoptWindow: TimeInterval = 10 * 60

    /// Ghi chú vừa xoá, đang chờ hết thời gian Hoàn tác mới xoá thật trong Apple Notes.
    struct PendingDeletion {
        var note: NoteItem
        let index: Int
    }
    @Published private(set) var pendingDeletion: PendingDeletion?

    /// Đổi được để kiểm thử mà không đụng tới Apple Notes thật.
    var bridge: NotesBridgeClient = .live
    /// Tắt trong kiểm thử: không tự đồng bộ nền, không hỏi quyền Tự động hoá.
    var timersEnabled = true
    var notesRunning: () -> Bool = { NotesAppleBridge.isNotesRunning }
    var undoWindow: TimeInterval = NotesSyncManager.deleteUndoSeconds
    /// Chờ bao lâu rồi mới ghi lại bản sửa vừa ghi thất bại (tránh gọi Notes dồn dập).
    var retryBackoff: TimeInterval = 30

    private weak var model: NotchModel?
    private var wsObservers: [NSObjectProtocol] = []
    private var pollTimer: Timer?
    private var debounceWork: DispatchWorkItem?
    private var deletionTimer: DispatchWorkItem?
    private var notchVisible = false
    private var libraryVisible = false
    private var fetchInFlight = false
    private var pendingFollowUpSync = false
    private var mutationEpoch: UInt64 = 0
    /// Lưu bản nháp mới dang dở khi người dùng bấm xem một ghi chú có sẵn, khôi phục khi bấm "+ Mới".
    private var stashedNewDraft: String?
    /// Các ghi chú đang được ghi lên Apple Notes (mỗi ghi chú chỉ ghi một lượt một lúc).
    private var writesInFlight: Set<UUID> = []
    private var createsInFlight = 0
    private var retryNotBefore: [UUID: Date] = [:]
    /// Id Apple Notes của ghi chú đang được xoá thật; ẩn khỏi danh sách cho tới khi xong.
    private var deletingAppleIDs: Set<String> = []
    /// Kết quả kiểm tra định dạng theo id Apple Notes, kèm giờ sửa lúc kiểm tra.
    private var richVerdicts: [String: (ms: Double, rich: Bool)] = [:]
    private var inspecting: Set<String> = []
    private var inspectFailedAt: [String: Date] = [:]

    private init() {}

    func attach(model: NotchModel) {
        self.model = model
    }

    /// Đang theo dõi Apple Notes (đã `start()`, chưa `stop()`). Khối Ghi chú & Lịch tắt thì false.
    private(set) var isRunning = false

    func setup(model: NotchModel) {
        attach(model: model)
        model.notesSyncFolder = Prefs.notesSyncFolder
        if !model.availableNoteFolders.contains(Self.defaultFolderName) {
            model.availableNoteFolders = [Self.defaultFolderName]
        }
        // Khối Ghi chú & Lịch đang tắt lúc mở app thì không gắn observer, không hỏi Apple Notes.
        start()
    }

    /// Gắn 4 observer theo dõi app Notes, đặt nhịp hỏi và đồng bộ lần đầu. Gọi lại khi đang chạy thì không làm gì.
    func start() {
        guard !isRunning, model != nil, FeatureCenter.shared.isEnabled(.notes) else { return }
        isRunning = true

        let wsnc = NSWorkspace.shared.notificationCenter
        wsObservers.forEach { wsnc.removeObserver($0) }
        wsObservers.removeAll()

        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let bid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            guard bid == NotesAppleBridge.bundleID else { return }
            MainActor.assumeIsolated {
                self?.scheduleSync(delay: 0.35, userInitiated: false)
                self?.refreshPollingCadence()
            }
        })
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let bid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            guard bid == NotesAppleBridge.bundleID else { return }
            MainActor.assumeIsolated {
                self?.refreshPollingCadence()
                self?.scheduleSync(delay: 0.6, userInitiated: false)
            }
        })
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let bid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            guard bid == NotesAppleBridge.bundleID else { return }
            MainActor.assumeIsolated {
                self?.refreshPollingCadence()
                self?.scheduleSync(delay: 1.5, userInitiated: false)
            }
        })
        wsObservers.append(wsnc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let bid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            guard bid == NotesAppleBridge.bundleID else { return }
            MainActor.assumeIsolated {
                self?.refreshPollingCadence()
            }
        })

        refreshPollingCadence()
        // Đồng bộ ngay lúc khởi động nếu Apple Notes đang chạy và đã được cấp quyền.
        if NotesAppleBridge.isNotesRunning && NotesAppleBridge.silentAutomationAuthorized() == true {
            scheduleSync(delay: 1.0, userInitiated: false)
        }
    }

    /// - Parameter flushPendingDelete: true khi tắt khối Ghi chú & Lịch: ghi chú đang chờ Hoàn tác được xoá thật ngay
    ///   (tôn trọng thao tác xoá của người dùng). Thoát app (mặc định false): ghi chú vừa xoá được giữ nguyên
    ///   (không xoá trong Apple Notes) vì việc xoá chạy nền không kịp xong trước khi app thoát.
    func stop(flushPendingDelete: Bool = false) {
        isRunning = false
        debounceWork?.cancel()
        debounceWork = nil
        pendingFollowUpSync = false
        if flushPendingDelete, let p = pendingDeletion {
            commitDeletion(p)
        }
        deletionTimer?.cancel()
        deletionTimer = nil
        pollTimer?.invalidate()
        pollTimer = nil
        let wsnc = NSWorkspace.shared.notificationCenter
        wsObservers.forEach { wsnc.removeObserver($0) }
        wsObservers.removeAll()
    }

    func setNotchNotesVisible(_ visible: Bool) {
        guard notchVisible != visible else { return }
        notchVisible = visible
        refreshPollingCadence()
        if visible {
            syncOnViewAppear()
        }
    }

    func setLibraryNotesVisible(_ visible: Bool) {
        guard libraryVisible != visible else { return }
        libraryVisible = visible
        refreshPollingCadence()
        if visible {
            syncOnViewAppear()
        }
    }

    /// Thư mục đích khi tạo ghi chú mới.
    var activeCreateFolder: String {
        let scope = model?.notesSyncFolder ?? Prefs.notesSyncFolder
        return scope == Self.allFoldersToken ? Self.defaultFolderName : scope
    }

    func displayFolderName(for scope: String) -> String {
        scope == Self.allFoldersToken ? L("Tất cả", "All") : scope
    }

    // MARK: - Logic thuần (kiểm thử được, không đụng tới Notes)

    /// 5 giây khi giao diện ghi chú đang mở hoặc Notes đang ở phía trước, 60 giây khi chạy nền.
    nonisolated static func pollInterval(uiVisible: Bool, notesFrontmost: Bool) -> TimeInterval {
        (uiVisible || notesFrontmost) ? 5.0 : 60.0
    }

    /// Chỉ báo "đã biết" khi có chữ trong bộ nhớ và chữ đó chắc chắn là bản của Apple Notes.
    nonisolated static func shouldSendAsKnown(_ n: NoteItem) -> Bool {
        n.appleNoteID != nil && n.savedToNotes && !n.pendingUpdate && !n.isLocked && !n.text.isEmpty
    }

    nonisolated static func knownForFetch(_ notes: [NoteItem]) -> [String: KnownRemoteNote] {
        var out: [String: KnownRemoteNote] = [:]
        for n in notes where shouldSendAsKnown(n) {
            guard let aid = n.appleNoteID, out[aid] == nil else { continue }
            out[aid] = KnownRemoteNote(modifiedMs: n.dateMs, text: n.text, hasAttachments: n.hasAttachments)
        }
        return out
    }

    /// Ghi chú chưa đồng bộ hoặc đang chờ ghi: không bao giờ được bỏ khi lưu xuống đĩa.
    nonisolated static func mustPersist(_ n: NoteItem) -> Bool {
        !n.savedToNotes || n.pendingUpdate
    }

    /// Giữ mọi ghi chú chưa đồng bộ / đang chờ ghi, và tối đa `syncedCap` ghi chú đã đồng bộ (mới nhất trước).
    nonisolated static func notesToPersist(_ notes: [NoteItem], syncedCap: Int = persistedSyncedCap) -> [NoteItem] {
        let synced = notes.filter { !mustPersist($0) }
        guard synced.count > syncedCap else { return notes }
        let keepIDs = Set(synced.sorted { $0.date > $1.date }.prefix(syncedCap).map(\.id))
        return notes.filter { mustPersist($0) || keepIDs.contains($0.id) }
    }

    /// Ghép danh sách trong app với ảnh chụp từ Apple Notes.
    /// - Ghi chú đang có bản sửa chờ ghi giữ nguyên chữ trong app (trừ khi Apple Notes đã có đúng chữ đó).
    /// - Ghi chú vừa xoá (đang chờ Hoàn tác hoặc đang xoá thật) không được sống lại.
    /// - Ghi chú chưa lưu được vào Apple Notes luôn được giữ.
    nonisolated static func reconcileNotes(
        local: [NoteItem],
        remote: [RemoteAppleNote],
        hiddenAppleIDs: Set<String> = [],
        now: Date = Date()
    ) -> NotesReconcileResult {
        var syncedByAppleID: [String: NoteItem] = [:]
        var pendingByAppleID: [String: NoteItem] = [:]
        var legacySavedByText: [String: NoteItem] = [:]
        var keptLocal: [NoteItem] = []

        for item in local {
            if item.pendingUpdate {
                if let aid = item.appleNoteID, pendingByAppleID[aid] == nil {
                    pendingByAppleID[aid] = item
                } else {
                    keptLocal.append(item)
                }
            } else if let aid = item.appleNoteID {
                if syncedByAppleID[aid] == nil { syncedByAppleID[aid] = item }
            } else if !item.savedToNotes {
                // Giữ lại ghi chú chưa lưu được (lỗi quyền / offline) để không bao giờ mất dữ liệu người dùng.
                keptLocal.append(item)
            } else {
                // Ghi chú từ phiên bản cũ chưa có appleNoteID: thử ghép theo nội dung; nếu đã bị xoá trong Notes thì bỏ.
                let key = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty && legacySavedByText[key] == nil {
                    legacySavedByText[key] = item
                }
            }
        }

        // Ghi chú chưa lưu mà Apple Notes vừa có ghi chú cùng chữ: lần tạo bị quá giờ nhưng thật ra đã xong.
        // Nhận mã đó thay vì hiện hai bản (và thay vì tạo thêm bản nữa khi thử lại).
        var unsavedByText: [String: UUID] = [:]
        for item in keptLocal where item.appleNoteID == nil {
            let key = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty && unsavedByText[key] == nil { unsavedByText[key] = item.id }
        }
        var adopted = Set<UUID>()

        var merged: [NoteItem] = []
        merged.reserveCapacity(remote.count + keptLocal.count)
        var survivingIDs = Set<UUID>()

        for r in remote {
            if hiddenAppleIDs.contains(r.appleID) { continue }
            if var pending = pendingByAppleID.removeValue(forKey: r.appleID) {
                pending.isLocked = r.isLocked
                pending.hasAttachments = r.hasAttachments
                let same = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    == pending.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if same && !r.isLocked {
                    // Apple Notes đã có đúng chữ này (lần ghi trước thật ra đã thành công): hết chờ.
                    pending.text = r.text
                    pending.date = r.modifiedDate
                    pending.savedToNotes = true
                    pending.pendingUpdate = false
                    pending.pendingBaseText = nil
                    pending.pendingBaseMs = nil
                }
                merged.append(pending)
                survivingIDs.insert(pending.id)
                continue
            }
            let localID: UUID
            if let existing = syncedByAppleID[r.appleID] {
                localID = existing.id
            } else if let legacy = legacySavedByText.removeValue(forKey: r.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                localID = legacy.id
            } else if now.timeIntervalSince(r.modifiedDate) < adoptWindow,
                      let id = unsavedByText.removeValue(forKey: r.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                localID = id
                adopted.insert(id)
            } else {
                localID = UUID()
            }
            merged.append(NoteItem(
                id: localID,
                appleNoteID: r.appleID,
                text: r.text,
                date: r.modifiedDate,
                savedToNotes: true,
                folderName: r.folderName,
                isLocked: r.isLocked,
                hasAttachments: r.hasAttachments
            ))
            survivingIDs.insert(localID)
        }

        // Bản sửa chờ ghi mà Apple Notes không còn trả về (bị xoá / chuyển thư mục): vẫn giữ,
        // lần ghi lại sẽ tạo ghi chú mới nếu ghi chú gốc đã mất.
        for (_, item) in pendingByAppleID {
            merged.append(item)
            survivingIDs.insert(item.id)
        }
        for item in keptLocal where !adopted.contains(item.id) {
            merged.append(item)
            survivingIDs.insert(item.id)
        }

        merged.sort { $0.date > $1.date }
        return NotesReconcileResult(merged: merged, survivingIDs: survivingIDs)
    }

    /// Danh sách để lưu xuống đĩa: gồm cả ghi chú đang chờ Hoàn tác (nếu thoát app lúc đó ghi chú vẫn còn).
    func notesForPersistence(_ notes: [NoteItem]) -> [NoteItem] {
        var all = notes
        if let p = pendingDeletion, !all.contains(where: { $0.id == p.note.id }) {
            all.insert(p.note, at: min(p.index, all.count))
        }
        return Self.notesToPersist(all)
    }

    private var hiddenAppleIDs: Set<String> {
        var ids = deletingAppleIDs
        if let aid = pendingDeletion?.note.appleNoteID { ids.insert(aid) }
        return ids
    }

    private func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func selectFolder(_ scope: String) {
        guard let m = model else { return }
        guard m.notesSyncFolder != scope else { return }
        // Bản nháp đang sửa dở: lưu như nút Lưu trước khi đổi thư mục, không để mất chữ.
        if let editID = m.editingNoteID,
           let item = m.notes.first(where: { $0.id == editID }),
           scope != Self.allFoldersToken,
           item.folderName != scope {
            commitChangedDraft()
            m.editingNoteID = nil
            m.noteDraft = ""
        }
        m.notesSyncFolder = scope
        Prefs.notesSyncFolder = scope
        mutationEpoch &+= 1
        syncFromNotes(userInitiated: true)
    }

    // MARK: - Thao tác của người dùng (Tạo / Sửa / Xoá / Mở trong Notes)

    /// Nếu bản nháp đã khác ghi chú đang mở thì lưu qua đúng đường của nút Lưu. Trả về `true` nếu đã lưu.
    @discardableResult
    private func commitChangedDraft() -> Bool {
        guard let m = model else { return false }
        let text = trimmed(m.noteDraft)
        guard !text.isEmpty else { return false }
        if let editID = m.editingNoteID {
            guard let existing = m.notes.first(where: { $0.id == editID }), existing.canEditInline else { return false }
            guard text != trimmed(existing.text) else { return false }
        }
        saveCurrentDraft()
        return true
    }

    func beginEditing(_ note: NoteItem) {
        guard let m = model else { return }
        // Nếu đang sửa một ghi chú khác và đã thay đổi nội dung → tự lưu thay đổi trước khi chuyển!
        if let prevID = m.editingNoteID, prevID != note.id {
            if let prev = m.notes.first(where: { $0.id == prevID }), prev.canEditInline {
                let trimmedPrev = trimmed(m.noteDraft)
                if !trimmedPrev.isEmpty && trimmedPrev != trimmed(prev.text) {
                    updateNote(prev, newText: trimmedPrev, silentStatus: true)
                }
            }
        } else if m.editingNoteID == nil {
            let raw = m.noteDraft
            if !trimmed(raw).isEmpty {
                stashedNewDraft = raw
            }
        }

        m.editingNoteID = note.id
        m.noteDraft = note.text
        if note.isLocked {
            m.noteStatus = L("Ghi chú có mật khẩu — mở trong Apple Notes để xem hoặc sửa", "Password-protected note — open in Apple Notes to view or edit")
        } else if note.hasAttachments {
            m.noteStatus = L("Ghi chú có ảnh/tệp đính kèm — mở trong Apple Notes để sửa không mất tệp", "Note has attachments — open in Apple Notes to keep media intact")
        } else {
            m.noteStatus = nil
            ensureInspected(note)
        }
    }

    func startNewNote() {
        guard let m = model else { return }
        // Bản nháp đang sửa dở được lưu như nút Lưu trước khi chuyển sang ghi chú mới.
        let stash = stashedNewDraft
        commitChangedDraft()
        m.editingNoteID = nil
        m.noteDraft = stash ?? ""
        stashedNewDraft = nil
        m.noteStatus = nil
    }

    func saveCurrentDraft() {
        guard let m = model else { return }
        let text = trimmed(m.noteDraft)
        guard !text.isEmpty else { return }

        if let editID = m.editingNoteID, let existing = m.notes.first(where: { $0.id == editID }) {
            guard existing.canEditInline else { return }
            updateNote(existing, newText: text, silentStatus: false)
        } else {
            createNote(text: text)
        }
    }

    private func createNote(text: String) {
        guard let m = model else { return }
        let folder = activeCreateFolder
        let item = NoteItem(text: text, date: Date(), savedToNotes: false, folderName: folder)
        mutationEpoch &+= 1
        m.notes.insert(item, at: 0)
        m.noteDraft = ""
        stashedNewDraft = nil
        m.noteNeedsAutomation = false
        m.notesSyncing = true
        m.noteStatus = L("Đang lưu vào Notes…", "Saving to Notes…")
        m.saveNotes()

        let localID = item.id
        let client = bridge
        createsInFlight += 1
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let remote = try await client.create(text, folder)
                self.createsInFlight -= 1
                guard let m = self.model else { return }
                m.notesSyncing = false
                Prefs.notesSyncAuthorizedOnce = true
                m.noteNeedsAutomation = false
                if let idx = m.notes.firstIndex(where: { $0.id == localID }) {
                    m.notes[idx].appleNoteID = remote.appleID
                    m.notes[idx].text = remote.text.isEmpty ? text : remote.text
                    m.notes[idx].date = remote.modifiedDate
                    m.notes[idx].folderName = remote.folderName
                    m.notes[idx].savedToNotes = true
                } else {
                    self.createdAfterDelete(localID, appleID: remote.appleID)
                }
                self.richVerdicts[remote.appleID] = (remote.modifiedMs, false)
                if !m.availableNoteFolders.contains(remote.folderName) {
                    m.availableNoteFolders.append(remote.folderName)
                }
                m.saveNotes()
                m.noteStatus = L("Đã lưu vào Notes (\(remote.folderName)) ✓", "Saved to Notes (\(remote.folderName)) ✓")
                self.refreshPollingCadence()
            } catch NotesBridgeError.permissionDenied {
                self.createsInFlight -= 1
                self.handlePermissionDenied(savingFallback: true)
            } catch {
                self.createsInFlight -= 1
                guard let m = self.model else { return }
                m.notesSyncing = false
                m.noteNeedsAutomation = false
                m.noteStatus = L("Chưa lưu được vào Notes, ghi chú vẫn được giữ trong app.", "Couldn't save to Notes; the note is still kept in the app.")
                Diag.log("Notes create error: \(error)")
            }
        }
    }

    /// Ghi nhận bản sửa vào danh sách ngay (kèm cờ "chờ ghi") rồi mới ghi lên Apple Notes.
    /// Nếu ghi không được, chữ vẫn nằm trong app và được ghi lại ở lần đồng bộ sau.
    private func updateNote(_ existing: NoteItem, newText: String, silentStatus: Bool) {
        guard let m = model, let idx = m.notes.firstIndex(where: { $0.id == existing.id }) else { return }
        mutationEpoch &+= 1
        var item = m.notes[idx]
        if !item.pendingUpdate {
            // Lần sửa đầu của chuỗi: nhớ bản Apple Notes đang có để lần ghi phát hiện được nếu bên kia đã đổi.
            let linked = item.appleNoteID != nil && item.savedToNotes
            item.pendingBaseText = linked ? item.text : nil
            item.pendingBaseMs = linked ? item.dateMs : nil
        }
        item.text = newText
        item.date = Date()
        item.pendingUpdate = true
        m.notes.remove(at: idx)
        m.notes.insert(item, at: 0)

        m.noteNeedsAutomation = false
        m.notesSyncing = true
        if !silentStatus {
            m.noteStatus = L("Đang cập nhật Notes…", "Updating Notes…")
        }
        m.saveNotes()
        pumpWrite(item.id, silent: silentStatus)
    }

    /// Ghi bản sửa đang chờ của một ghi chú lên Apple Notes. Mỗi ghi chú chỉ ghi một lượt một lúc;
    /// nếu người dùng sửa tiếp trong lúc đang ghi thì ghi tiếp ngay sau đó.
    private func pumpWrite(_ localID: UUID, silent: Bool) {
        guard let m = model,
              !writesInFlight.contains(localID),
              let idx = m.notes.firstIndex(where: { $0.id == localID }),
              Self.needsWrite(m.notes[idx]) else { return }
        let item = m.notes[idx]
        let sentText = item.text
        let linked = item.appleNoteID != nil
        let request = NotesUpdateRequest(
            noteID: item.appleNoteID,
            text: sentText,
            folderName: item.folderName ?? activeCreateFolder,
            expectedMs: linked ? item.pendingBaseMs : nil,
            expectedText: linked ? item.pendingBaseText : nil
        )
        writesInFlight.insert(localID)
        let client = bridge
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let remote = try await client.update(request)
                self.writeSucceeded(localID, sentText: sentText, remote: remote, silent: silent)
            } catch NotesBridgeError.richNote(let remote) {
                self.divertEdit(localID, reason: .rich, remote: remote)
            } catch NotesBridgeError.conflict(let remote) {
                self.divertEdit(localID, reason: .conflict, remote: remote)
            } catch NotesBridgeError.hasAttachments {
                self.divertEdit(localID, reason: .attachments, remote: nil)
            } catch NotesBridgeError.locked {
                self.divertEdit(localID, reason: .locked, remote: nil)
            } catch NotesBridgeError.permissionDenied {
                self.writeFailed(localID, permissionDenied: true, error: nil)
            } catch {
                self.writeFailed(localID, permissionDenied: false, error: error)
            }
        }
    }

    private func writeSucceeded(_ localID: UUID, sentText: String, remote: RemoteAppleNote, silent: Bool) {
        writesInFlight.remove(localID)
        guard let m = model else { return }
        m.notesSyncing = false
        Prefs.notesSyncAuthorizedOnce = true
        m.noteNeedsAutomation = false
        retryNotBefore[localID] = nil
        guard let idx = m.notes.firstIndex(where: { $0.id == localID }) else {
            createdAfterDelete(localID, appleID: remote.appleID)
            return
        }
        if !m.availableNoteFolders.contains(remote.folderName) {
            m.availableNoteFolders.append(remote.folderName)
        }
        richVerdicts[remote.appleID] = (remote.modifiedMs, false)
        m.notes[idx].appleNoteID = remote.appleID
        m.notes[idx].folderName = remote.folderName
        m.notes[idx].savedToNotes = true
        m.notes[idx].isRich = false
        let syncedText = remote.text.isEmpty ? sentText : remote.text
        let editedAgain = trimmed(m.notes[idx].text) != trimmed(sentText)
        if editedAgain {
            // Người dùng sửa tiếp trong lúc đang ghi: giữ chữ mới, và lần ghi kế tiếp so với bản vừa ghi.
            m.notes[idx].pendingBaseText = syncedText
            m.notes[idx].pendingBaseMs = remote.modifiedMs
        } else {
            m.notes[idx].text = syncedText
            m.notes[idx].date = remote.modifiedDate
            m.notes[idx].pendingUpdate = false
            m.notes[idx].pendingBaseText = nil
            m.notes[idx].pendingBaseMs = nil
            if m.editingNoteID == localID && trimmed(m.noteDraft) == trimmed(sentText) {
                m.noteDraft = syncedText
            }
            if !silent {
                m.noteStatus = L("Đã đồng bộ với Notes ✓", "Synced with Notes ✓")
            }
        }
        m.saveNotes()
        if editedAgain { pumpWrite(localID, silent: true) }
        refreshPollingCadence()
    }

    /// Ghi chú bị xoá trong lúc lần ghi còn chạy: đừng để bản trong Apple Notes sống lại.
    /// Còn trong thời gian Hoàn tác thì gắn mã vào ghi chú chờ xoá (xoá thật sẽ xoá nó, Hoàn tác thì còn liên kết);
    /// hết rồi thì xoá luôn bên Apple Notes.
    private func createdAfterDelete(_ localID: UUID, appleID: String) {
        if pendingDeletion?.note.id == localID {
            pendingDeletion?.note.appleNoteID = appleID
            pendingDeletion?.note.savedToNotes = true
            model?.saveNotes()
            return
        }
        deletingAppleIDs.insert(appleID)
        let client = bridge
        Task { @MainActor [weak self] in
            do { try await client.delete(appleID) } catch { Diag.log("Notes orphan delete error: \(error)") }
            self?.deletingAppleIDs.remove(appleID)
        }
    }

    private enum DivertReason {
        case rich, conflict, attachments, locked
    }

    /// Apple Notes từ chối vì ghi chú có định dạng / đã bị sửa / có tệp / bị khoá. Ghi chú trên Apple Notes
    /// không bị đụng tới; bản sửa của người dùng được giữ thành ghi chú mới trong app. Không bên nào bị mất.
    private func divertEdit(_ localID: UUID, reason: DivertReason, remote: RemoteAppleNote?) {
        writesInFlight.remove(localID)
        guard let m = model else { return }
        m.notesSyncing = false
        m.noteNeedsAutomation = false
        retryNotBefore[localID] = nil
        guard let idx = m.notes.firstIndex(where: { $0.id == localID }) else { return }
        mutationEpoch &+= 1

        var original = m.notes[idx]
        let userText = original.text
        // Trả ghi chú gốc về đúng bản đang có trên Apple Notes.
        if let r = remote, !r.text.isEmpty {
            original.text = r.text
            original.date = r.modifiedDate
        } else {
            if let base = original.pendingBaseText { original.text = base }
            if let ms = original.pendingBaseMs { original.date = Date(timeIntervalSince1970: ms / 1000.0) }
        }
        original.pendingUpdate = false
        original.pendingBaseText = nil
        original.pendingBaseMs = nil
        original.savedToNotes = true
        switch reason {
        case .rich:
            original.isRich = true
            if let aid = original.appleNoteID { richVerdicts[aid] = (original.dateMs, true) }
        case .attachments:
            original.hasAttachments = true
        case .locked:
            original.isLocked = true
        case .conflict:
            break
        }
        m.notes[idx] = original

        var copy: NoteItem?
        if trimmed(userText) != trimmed(original.text) {
            let c = NoteItem(text: userText, date: Date(), savedToNotes: false, folderName: original.folderName)
            m.notes.insert(c, at: 0)
            copy = c
        }
        if m.editingNoteID == localID, let c = copy {
            // Cho người dùng tiếp tục ngay trên bản của mình; chữ trong ô soạn không bị đổi.
            m.editingNoteID = c.id
        }
        switch reason {
        case .conflict:
            m.noteStatus = L("Ghi chú vừa được sửa trong Apple Notes nên không ghi đè. Bản sửa của bạn được giữ thành ghi chú mới trong app.",
                             "This note was just changed in Apple Notes, so it wasn't overwritten. Your edit is kept as a new note in the app.")
        case .rich:
            m.noteStatus = L("Ghi chú này có định dạng nên không ghi đè. Bản sửa của bạn được giữ thành ghi chú mới trong app.",
                             "This note has formatting, so it wasn't overwritten. Your edit is kept as a new note in the app.")
        case .attachments:
            m.noteStatus = L("Ghi chú có tệp đính kèm nên không ghi đè. Bản sửa của bạn được giữ thành ghi chú mới trong app.",
                             "This note has attachments, so it wasn't overwritten. Your edit is kept as a new note in the app.")
        case .locked:
            m.noteStatus = L("Ghi chú đang khoá nên không ghi đè. Bản sửa của bạn được giữ thành ghi chú mới trong app.",
                             "This note is locked, so it wasn't overwritten. Your edit is kept as a new note in the app.")
        }
        m.saveNotes()
        syncFromNotes(userInitiated: false)
    }

    private func writeFailed(_ localID: UUID, permissionDenied: Bool, error: Error?) {
        writesInFlight.remove(localID)
        retryNotBefore[localID] = Date().addingTimeInterval(retryBackoff)
        guard let m = model else { return }
        if permissionDenied {
            handlePermissionDenied(savingFallback: true)
            return
        }
        m.notesSyncing = false
        m.noteStatus = L("Chưa cập nhật được vào Notes. Bản sửa được giữ trong app và sẽ tự thử lại.",
                         "Couldn't update Notes. Your edit is kept in the app and will be retried.")
        if let error { Diag.log("Notes update error: \(error)") }
    }

    /// Có bản sửa chờ ghi, hoặc chưa từng lưu được vào Apple Notes (lần tạo bị lỗi / quá giờ).
    nonisolated static func needsWrite(_ n: NoteItem) -> Bool {
        n.pendingUpdate || (n.appleNoteID == nil && !n.savedToNotes)
    }

    /// Sau mỗi lần đồng bộ thành công: ghi lại các bản sửa còn chờ và ghi chú chưa lưu được.
    private func retryPendingWrites() {
        guard let m = model else { return }
        let now = Date()
        for n in m.notes where Self.needsWrite(n) && !writesInFlight.contains(n.id) {
            if let until = retryNotBefore[n.id], until > now { continue }
            pumpWrite(n.id, silent: true)
        }
    }

    // MARK: Xoá có Hoàn tác

    /// Ẩn ghi chú ngay, chỉ xoá thật trong Apple Notes sau khi hết thời gian Hoàn tác.
    func delete(_ note: NoteItem) {
        guard let m = model else { return }
        // Xoá tiếp ghi chú thứ hai thì xoá thật ghi chú thứ nhất ngay.
        if let previous = pendingDeletion { commitDeletion(previous) }
        let removedIndex = m.notes.firstIndex(where: { $0.id == note.id }) ?? 0
        mutationEpoch &+= 1
        withAnimation(HoverAnim.micro) {
            m.notes.removeAll { $0.id == note.id }
            if m.editingNoteID == note.id {
                m.editingNoteID = nil
                m.noteDraft = ""
            }
        }
        pendingDeletion = PendingDeletion(note: note, index: removedIndex)
        m.noteStatus = nil
        m.saveNotes()

        deletionTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let p = self.pendingDeletion else { return }
                self.commitDeletion(p)
            }
        }
        deletionTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + undoWindow, execute: work)
    }

    func undoDelete() {
        guard let m = model, let p = pendingDeletion else { return }
        deletionTimer?.cancel()
        deletionTimer = nil
        mutationEpoch &+= 1
        withAnimation(HoverAnim.micro) {
            pendingDeletion = nil
            if !m.notes.contains(where: { $0.id == p.note.id }) {
                m.notes.insert(p.note, at: min(p.index, m.notes.count))
            }
        }
        m.noteStatus = nil
        m.saveNotes()
    }

    private func commitDeletion(_ p: PendingDeletion) {
        deletionTimer?.cancel()
        deletionTimer = nil
        if pendingDeletion?.note.id == p.note.id { pendingDeletion = nil }
        guard let m = model else { return }
        m.saveNotes()

        guard let appleID = p.note.appleNoteID else { return }
        deletingAppleIDs.insert(appleID)
        m.notesSyncing = true
        m.noteStatus = L("Đang xoá khỏi Notes…", "Deleting from Notes…")
        let client = bridge
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await client.delete(appleID)
                self.deletingAppleIDs.remove(appleID)
                guard let m = self.model else { return }
                m.notesSyncing = false
                Prefs.notesSyncAuthorizedOnce = true
                m.noteNeedsAutomation = false
                m.noteStatus = L("Đã xoá đồng bộ với Notes ✓", "Deleted & synced with Notes ✓")
            } catch NotesBridgeError.permissionDenied {
                self.deletingAppleIDs.remove(appleID)
                // Khôi phục lại thẻ nếu chưa có quyền xoá trong Apple Notes để trạng thái luôn đúng sự thật.
                self.restoreDeleted(p)
                self.handlePermissionDenied(savingFallback: false)
            } catch {
                self.deletingAppleIDs.remove(appleID)
                self.restoreDeleted(p)
                guard let m = self.model else { return }
                m.notesSyncing = false
                m.noteStatus = p.note.isLocked
                    ? L("Ghi chú có mật khẩu cần mở khoá trong Apple Notes để xoá", "Unlock password-protected notes in Apple Notes to delete")
                    : L("Chưa xoá được trong Notes", "Couldn't delete in Notes")
                Diag.log("Notes delete error: \(error)")
            }
        }
    }

    private func restoreDeleted(_ p: PendingDeletion) {
        guard let m = model, !m.notes.contains(where: { $0.id == p.note.id }) else { return }
        mutationEpoch &+= 1
        m.notes.insert(p.note, at: min(p.index, m.notes.count))
        m.saveNotes()
    }

    func openInAppleNotes(_ note: NoteItem, collapseNotch: Bool = false) {
        guard let appleID = note.appleNoteID else { return }
        if collapseNotch {
            AppDelegate.shared?.controller.collapse(restoreFocus: false)
        }
        let client = bridge
        Task { @MainActor [weak self] in
            do {
                try await client.openInNotes(appleID)
            } catch NotesBridgeError.permissionDenied {
                self?.handlePermissionDenied(savingFallback: false)
            } catch {
                Diag.log("Notes open error: \(error)")
            }
        }
    }

    // MARK: - Kiểm tra định dạng khi mở ghi chú để sửa

    /// Mở ghi chú đã đồng bộ để sửa: hỏi Apple Notes một lần xem nó có định dạng không.
    /// Có định dạng → chỉ xem; việc sửa phải làm trong Apple Notes.
    private func ensureInspected(_ note: NoteItem) {
        guard let aid = note.appleNoteID, note.savedToNotes, !note.pendingUpdate, !note.isLocked, !note.hasAttachments else { return }
        // Notes đang đóng thì không mở nó lên chỉ để xem trước: lúc ghi, kịch bản cập nhật vẫn tự kiểm tra lại.
        guard notesRunning() else { return }
        if let v = richVerdicts[aid], abs(v.ms - note.dateMs) < 1 { return }
        if inspecting.contains(aid) { return }
        if let failed = inspectFailedAt[aid], Date().timeIntervalSince(failed) < 30 { return }
        inspecting.insert(aid)
        let client = bridge
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await client.inspect(aid)
                self.inspecting.remove(aid)
                self.applyInspection(aid, result)
            } catch {
                self.inspecting.remove(aid)
                self.inspectFailedAt[aid] = Date()
                Diag.log("Notes inspect error: \(error)")
            }
        }
    }

    private func applyInspection(_ aid: String, _ r: NoteInspection) {
        guard let m = model, r.exists, !r.locked else { return }
        richVerdicts[aid] = (r.modifiedMs, r.rich)
        guard let idx = m.notes.firstIndex(where: { $0.appleNoteID == aid }) else { return }
        guard m.notes[idx].isRich != r.rich else { return }
        m.notes[idx].isRich = r.rich
        guard r.rich, m.editingNoteID == m.notes[idx].id else { return }
        // Ghi chú đang mở hoá ra có định dạng. Nếu người dùng đã kịp gõ thêm thì giữ chữ đó thành ghi chú mới.
        let note = m.notes[idx]
        let draft = trimmed(m.noteDraft)
        if !draft.isEmpty && draft != trimmed(note.text) {
            let copy = NoteItem(text: draft, date: Date(), savedToNotes: false, folderName: note.folderName)
            m.notes.insert(copy, at: 0)
            m.saveNotes()
            m.noteStatus = L("Ghi chú này có định dạng nên chỉ xem. Chữ bạn vừa gõ được giữ thành ghi chú mới trong app.",
                             "This note has formatting, so it is view-only. What you typed is kept as a new note in the app.")
        }
        m.noteDraft = note.text
    }

    // MARK: - Đồng bộ từ Apple Notes → Super Notch

    private func syncOnViewAppear() {
        guard timersEnabled else { return }
        // Nếu Apple Notes đang chạy → đồng bộ ngay nếu đã có quyền (hoặc chưa từng bị từ chối sau khi từng đồng bộ).
        if NotesAppleBridge.isNotesRunning {
            let auth = NotesAppleBridge.silentAutomationAuthorized()
            if auth == false {
                model?.noteNeedsAutomation = true
                return
            }
            if auth == true || Prefs.notesSyncAuthorizedOnce {
                syncFromNotes(userInitiated: false)
            }
        }
    }

    func scheduleSync(delay: TimeInterval, userInitiated: Bool) {
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.syncFromNotes(userInitiated: userInitiated)
            }
        }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// `fromTimer`: nhịp định kỳ không xếp hàng thêm lượt đọc nếu một lượt đang chạy (không bao giờ chạy chồng nhau).
    func syncFromNotes(userInitiated: Bool, fromTimer: Bool = false) {
        guard let m = model else { return }
        if !userInitiated {
            // Khối Ghi chú & Lịch tắt: không tự hỏi Apple Notes (kể cả lượt hẹn sẵn / lượt nối tiếp còn sót).
            guard isRunning else { return }
            // Đồng bộ nền tự động không tự mở Apple Notes khi app Notes đang đóng.
            guard NotesAppleBridge.isNotesRunning else { return }
            let auth = NotesAppleBridge.silentAutomationAuthorized()
            if auth == false {
                m.noteNeedsAutomation = true
                return
            }
            if auth == nil && !Prefs.notesSyncAuthorizedOnce { return }
        }
        if fetchInFlight {
            if !fromTimer { pendingFollowUpSync = true }
            return
        }

        let scope = m.notesSyncFolder
        let startEpoch = mutationEpoch
        let known = Self.knownForFetch(m.notes)
        let client = bridge
        fetchInFlight = true
        pendingFollowUpSync = false
        if userInitiated {
            m.notesSyncing = true
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await client.fetch(scope, known)
                self.fetchInFlight = false
                guard let m = self.model else { return }
                m.notesSyncing = false
                Prefs.notesSyncAuthorizedOnce = true
                m.noteNeedsAutomation = false
                // Nếu có thao tác tạo/sửa/xoá cục bộ chen giữa lúc fetch → bỏ ảnh chụp cũ và đồng bộ lại 1 nhịp.
                // Đang tạo ghi chú mới thì cũng bỏ, kẻo ghi chú vừa tạo hiện thành hai bản.
                if self.mutationEpoch != startEpoch || m.notesSyncFolder != scope || self.createsInFlight > 0 {
                    if self.pendingFollowUpSync {
                        self.pendingFollowUpSync = false
                        self.syncFromNotes(userInitiated: false)
                    }
                    return
                }
                self.reconcile(snapshot: snapshot, userInitiated: userInitiated)
                self.retryPendingWrites()
                if self.pendingFollowUpSync {
                    self.pendingFollowUpSync = false
                    self.syncFromNotes(userInitiated: false)
                }
            } catch NotesBridgeError.permissionDenied {
                self.fetchInFlight = false
                self.pendingFollowUpSync = false
                self.handlePermissionDenied(savingFallback: false)
            } catch {
                self.fetchInFlight = false
                self.pendingFollowUpSync = false
                self.model?.notesSyncing = false
                if userInitiated {
                    self.model?.noteStatus = L("Không đồng bộ được với Apple Notes", "Couldn't sync with Apple Notes")
                }
                Diag.log("Notes sync error: \(error)")
            }
        }
    }

    private func reconcile(snapshot: RemoteNotesSnapshot, userInitiated: Bool) {
        guard let m = model else { return }

        // 1. Cập nhật danh sách thư mục có sẵn từ Apple Notes (luôn có "Super Notch").
        var folders = snapshot.folders
        if !folders.contains(Self.defaultFolderName) {
            folders.insert(Self.defaultFolderName, at: 0)
        }
        if m.availableNoteFolders != folders {
            m.availableNoteFolders = folders
        }

        // 2. Ghép bản ghi cũ theo appleNoteID (giữ ổn định UUID để không giật UI / không mất selection).
        let prevEditingID = m.editingNoteID
        let prevEditingText = prevEditingID.flatMap { eid in m.notes.first(where: { $0.id == eid })?.text }

        var result = Self.reconcileNotes(local: m.notes, remote: snapshot.notes, hiddenAppleIDs: hiddenAppleIDs)
        // Giữ kết quả kiểm tra định dạng nếu ghi chú chưa đổi kể từ lúc kiểm tra.
        for i in result.merged.indices {
            guard let aid = result.merged[i].appleNoteID, let v = richVerdicts[aid] else { continue }
            if abs(v.ms - result.merged[i].dateMs) < 1 { result.merged[i].isRich = v.rich }
        }
        let survivingIDs = result.survivingIDs
        if m.notes != result.merged {
            m.notes = result.merged
            m.saveNotes()
        }

        // 3. Đồng bộ trực tiếp với ghi chú đang mở trong trình sửa nếu có thay đổi từ Apple Notes.
        if let editID = prevEditingID {
            if let updated = m.notes.first(where: { $0.id == editID }) {
                if let prevText = prevEditingText, updated.text != prevText {
                    let userHasUnsavedEdits = trimmed(m.noteDraft) != trimmed(prevText)
                    if !userHasUnsavedEdits {
                        m.noteDraft = updated.text
                        m.noteStatus = L("Đã cập nhật thay đổi từ Apple Notes", "Updated with changes from Apple Notes")
                    } else {
                        m.noteStatus = L("Ghi chú vừa được sửa trong Apple Notes", "Note was modified in Apple Notes")
                    }
                }
                ensureInspected(updated)
            } else if !survivingIDs.contains(editID) {
                // Ghi chú đang sửa đã bị xoá bên Apple Notes!
                let userHasUnsavedEdits = prevEditingText.map {
                    trimmed(m.noteDraft) != trimmed($0)
                } ?? false
                m.editingNoteID = nil
                if !userHasUnsavedEdits {
                    m.noteDraft = ""
                    m.noteStatus = L("Ghi chú vừa bị xoá trong Apple Notes", "Note was deleted in Apple Notes")
                } else {
                    m.noteStatus = L("Ghi chú đã bị xoá trong Notes — bản gõ được giữ thành ghi chú mới", "Deleted in Notes — your unsaved text is kept as a new draft")
                }
            }
        } else if userInitiated {
            m.noteStatus = L("Đã đồng bộ \(snapshot.notes.count) ghi chú từ Notes ✓", "Synced \(snapshot.notes.count) note(s) from Notes ✓")
        }
    }

    private func handlePermissionDenied(savingFallback: Bool) {
        guard let m = model else { return }
        m.notesSyncing = false
        m.noteNeedsAutomation = true
        if savingFallback {
            m.noteStatus = L(
                "Chưa có quyền Tự động hoá cho Notes. Ghi chú vẫn được giữ trong app.",
                "Automation permission for Notes is off. Your note is kept in the app."
            )
        } else {
            m.noteStatus = L(
                "Bật quyền Tự động hoá → Super Notch → Notes để đồng bộ hai chiều.",
                "Turn on Automation → Super Notch → Notes for two-way sync."
            )
        }
    }

    // MARK: - Nhịp đồng bộ thích ứng (0% CPU khi Notes không chạy)

    private func refreshPollingCadence() {
        pollTimer?.invalidate()
        pollTimer = nil

        guard isRunning, timersEnabled, NotesAppleBridge.isNotesRunning else { return }
        let interval = Self.pollInterval(
            uiVisible: notchVisible || libraryVisible,
            notesFrontmost: NotesAppleBridge.isNotesFrontmost
        )

        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncFromNotes(userInitiated: false, fromTimer: true)
            }
        }
    }
}

/// Giữ alias tương thích `NotesSaver.save(m)` cho các lệnh gọi cũ.
enum NotesSaver {
    @MainActor
    static func save(_ m: NotchModel) {
        NotesSyncManager.shared.saveCurrentDraft()
    }
}

// MARK: - Giao diện Ghi chú trên Tai thỏ

/// Hàng nổi bật của Ghi chú: 2 mục con (Ghi chú / Lịch & Việc) và huy hiệu lịch khi đang ở Lịch & Việc.
struct NotesHeaderAccessory: View {
    @ObservedObject var m: NotchModel

    var body: some View {
        HStack(spacing: 6) {
            NotchSubTabBar(items: NotesHubSubTab.allCases, selection: $m.notesSubTab, tint: Tab.notes.tint)
            Spacer(minLength: 0)
            if m.notesSubTab == .schedule {
                NotesScheduleHeaderBadge()
            }
        }
    }
}

struct NotesView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var sync = NotesSyncManager.shared
    @ObservedObject private var features = FeatureCenter.shared
    @FocusState private var focused: Bool

    private var editingNote: NoteItem? {
        guard let id = m.editingNoteID else { return nil }
        return m.notes.first(where: { $0.id == id })
    }

    private var canSaveDraft: Bool {
        let trimmed = m.noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let editing = editingNote {
            guard editing.canEditInline else { return false }
            return trimmed != editing.text.trimmingCharacters(in: .whitespacesAndNewlines) || !editing.isInSync
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                switch m.notesSubTab {
                case .notes:
                    HStack(alignment: .top, spacing: 12) {
                        editorColumn
                        recentColumn
                    }
                    .onAppear {
                        NotesSyncManager.shared.setNotchNotesVisible(true)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { focused = true }
                    }
                    .onDisappear {
                        NotesSyncManager.shared.setNotchNotesVisible(false)
                    }
                case .schedule:
                    // Khối Tập trung tắt thì không có nút bắt đầu Pomodoro (không chạy Pomodoro, không chuyển mục).
                    CalendarScheduleView(onStartPomodoro: features.enabled.contains(.timer) ? { taskTitle in
                        guard FeatureCenter.shared.isEnabled(.timer) else { return }
                        PomodoroEngine.shared.start(taskTitle: taskTitle)
                        withAnimation(HoverAnim.layout) {
                            m.timerSubTab = .pomodoro
                            m.tab = .timer
                        }
                    } : nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var editorColumn: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let editing = editingNote {
                HStack(spacing: 6) {
                    Image(systemName: editing.isLocked ? "lock.fill" : (editing.hasAttachments ? "paperclip" : (editing.isRich ? "doc.richtext" : "pencil.line")))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(editing.canEditInline ? NotchPalette.accent : NotchPalette.warning)
                    Text(editing.canEditInline ? L("Đang sửa", "Editing") : L("Chỉ xem", "Read-only"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                    if let folder = editing.folderName {
                        Text("· \(folder)")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.48))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        if editing.appleNoteID != nil {
                            NotchMiniIconButton(
                                symbol: "arrow.up.forward.app",
                                size: 22,
                                iconSize: 10,
                                help: L("Mở trong Apple Notes", "Open in Apple Notes")
                            ) {
                                NotesSyncManager.shared.openInAppleNotes(editing, collapseNotch: true)
                            }
                        }
                        NotchMiniIconButton(
                            symbol: "trash",
                            size: 22,
                            iconSize: 10,
                            foreground: NotchPalette.destructiveSoftText,
                            tint: NotchPalette.destructive,
                            help: L("Xoá ghi chú này", "Delete this note")
                        ) {
                            NotesSyncManager.shared.delete(editing)
                        }
                        Button(L("+ Mới", "+ New")) {
                            NotesSyncManager.shared.startNewNote()
                            focused = true
                        }
                        .buttonStyle(NotchButtonStyle(.secondary, size: .micro))
                    }
                    .layoutPriority(1)
                }
            }

            if let editing = editingNote, !editing.canEditInline {
                readOnlyCard(for: editing, height: 100)
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $m.noteDraft)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .focused($focused)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 7)
                        .onKeyPress(.return, phases: .down) { press in
                            if press.modifiers.contains(.command) {
                                NotesSyncManager.shared.saveCurrentDraft()
                                return .handled
                            }
                            return .ignored
                        }
                        .onKeyPress(characters: CharacterSet(charactersIn: "sS"), phases: .down) { press in
                            if press.modifiers.contains(.command) {
                                NotesSyncManager.shared.saveCurrentDraft()
                                return .handled
                            }
                            return .ignored
                        }
                    if m.noteDraft.isEmpty {
                        Text(L("Gõ ý tưởng… Enter xuống dòng, ⌘Enter lưu", "Type an idea… Enter for new line, ⌘Enter to save"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white.opacity(0.35))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: editingNote == nil ? 124 : 96)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.09)))
                .hoverOutline()
            }

            HStack(spacing: 6) {
                if sync.pendingDeletion != nil {
                    NoteUndoDeleteRow(fontSize: 10.5, buttonSize: .compact) {
                        NotesSyncManager.shared.undoDelete()
                    }
                    .layoutPriority(1)
                } else {
                    Text(m.noteStatus ?? defaultStatusHint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(m.noteNeedsAutomation ? NotchPalette.warning : NotchPalette.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    if m.noteNeedsAutomation {
                        Button(L("Tự động hoá", "Automation")) {
                            PermissionCenter.shared.openSettings(for: .automation, collapseNotch: true)
                        }
                        .buttonStyle(NotchButtonStyle(.primary, tint: NotchPalette.warning, size: .compact))
                    }
                    if let editing = editingNote, !editing.canEditInline, editing.appleNoteID != nil {
                        Button(L("Mở Notes", "Open Notes")) {
                            NotesSyncManager.shared.openInAppleNotes(editing, collapseNotch: true)
                        }
                        .buttonStyle(NotchButtonStyle(.primary, size: .compact))
                    } else {
                        Button(editingNote != nil ? L("Cập nhật", "Update") : L("Lưu vào Notes", "Save to Notes")) {
                            NotesSyncManager.shared.saveCurrentDraft()
                        }
                        .buttonStyle(NotchButtonStyle(.primary, size: .compact))
                        .disabled(!canSaveDraft)
                    }
                    NotchMiniIconButton(
                        symbol: "arrow.up.left.and.arrow.down.right",
                        size: 26,
                        iconSize: 11,
                        help: L("Mở bảng lớn", "Open Big Board")
                    ) {
                        AppDelegate.shared?.showLibrary(.notes)
                    }
                }
                .layoutPriority(1)
            }
        }
    }

    private var defaultStatusHint: String {
        if let editing = editingNote {
            if !editing.canEditInline {
                return L("Chỉ xem · mở trong Apple Notes để sửa", "View only · open in Apple Notes to edit")
            }
            return L("⌘Enter hoặc ⌘S để đồng bộ thay đổi", "⌘Enter or ⌘S to sync changes")
        }
        let target = NotesSyncManager.shared.activeCreateFolder
        return L("Đồng bộ hai chiều · thư mục \(target)", "Two-way sync · \(target) folder")
    }

    private func readOnlyCard(for note: NoteItem, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(
                note.isLocked
                    ? L("Ghi chú này được bảo vệ bằng mật khẩu trong Apple Notes.", "This note is password-protected in Apple Notes.")
                    : (note.hasAttachments
                        ? L("Ghi chú có hình ảnh hoặc tệp đính kèm. Mở trong Apple Notes để chỉnh sửa an toàn.", "This note contains images or attachments. Open in Apple Notes to edit safely.")
                        : L("Ghi chú này có định dạng (danh sách, ảnh, liên kết…). Sửa trong Apple Notes để không mất định dạng.", "This note has formatting (lists, images, links…). Edit it in Apple Notes to keep it."))
            )
            .font(.system(size: 10.5))
            .foregroundStyle(NotchPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            if note.isLocked {
                Text(note.titleLine)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Spacer(minLength: 0)
            } else if !note.text.isEmpty {
                Divider().opacity(0.2)
                ScrollView(.vertical, showsIndicators: false) {
                    Text(note.text.replacingOccurrences(of: "\u{FFFC}", with: L("[Tệp đính kèm]", "[Attachment]")))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NotchPalette.warning.opacity(0.32), lineWidth: 1))
    }

    private var recentColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(L("Gần đây", "Recent"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.58))
                if !m.notes.isEmpty {
                    Text("\(m.notes.count)")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 2)
                NotchFolderMenu(m: m, compact: true, maxLabelChars: 11)
                NotchMiniIconButton(
                    symbol: "arrow.triangle.2.circlepath",
                    size: 22,
                    iconSize: 10,
                    foreground: m.notesSyncing ? NotchPalette.accent : .white.opacity(0.82),
                    help: L("Đồng bộ với Apple Notes", "Sync with Apple Notes")
                ) {
                    NotesSyncManager.shared.syncFromNotes(userInitiated: true)
                }
                .disabled(m.notesSyncing)
            }

            if m.notes.isEmpty {
                VStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Image(systemName: m.notesSyncing ? "arrow.triangle.2.circlepath" : "note.text")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.28))
                    Text(m.notesSyncing ? L("Đang đồng bộ…", "Syncing…") : L("Chưa có ghi chú nào", "No notes yet"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.42))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 128)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(m.notes.prefix(50)) { n in
                            NotchNoteRow(
                                note: n,
                                selected: m.editingNoteID == n.id,
                                showFolder: m.notesSyncFolder == NotesSyncManager.allFoldersToken
                            ) {
                                NotesSyncManager.shared.beginEditing(n)
                                if n.canEditInline { focused = true }
                            } onDelete: {
                                NotesSyncManager.shared.delete(n)
                            } onOpenInNotes: {
                                NotesSyncManager.shared.openInAppleNotes(n, collapseNotch: true)
                            }
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(height: 128)
            }
        }
        .frame(width: 232)
    }
}

private struct NotchFolderMenu: View {
    @ObservedObject var m: NotchModel
    var compact: Bool = true
    var maxLabelChars: Int = 16

    private var menuTitle: String {
        let raw = NotesSyncManager.shared.displayFolderName(for: m.notesSyncFolder)
        guard raw.count > maxLabelChars else { return raw }
        return String(raw.prefix(maxLabelChars - 1)) + "…"
    }

    var body: some View {
        NotchPillMenu(
            title: menuTitle,
            symbol: "folder",
            compact: compact
        ) {
            Button {
                NotesSyncManager.shared.selectFolder(NotesSyncManager.defaultFolderName)
            } label: {
                if m.notesSyncFolder == NotesSyncManager.defaultFolderName {
                    Label(NotesSyncManager.defaultFolderName, systemImage: "checkmark")
                } else {
                    Text(NotesSyncManager.defaultFolderName)
                }
            }
            Button {
                NotesSyncManager.shared.selectFolder(NotesSyncManager.allFoldersToken)
            } label: {
                let title = L("Tất cả thư mục", "All Folders")
                if m.notesSyncFolder == NotesSyncManager.allFoldersToken {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }
            let extraFolders = m.availableNoteFolders.filter { $0 != NotesSyncManager.defaultFolderName }
            if !extraFolders.isEmpty {
                Divider()
                ForEach(extraFolders, id: \.self) { folder in
                    Button {
                        NotesSyncManager.shared.selectFolder(folder)
                    } label: {
                        if m.notesSyncFolder == folder {
                            Label(folder, systemImage: "checkmark")
                        } else {
                            Text(folder)
                        }
                    }
                }
            }
        }
    }
}

private struct NotchNoteRow: View {
    let note: NoteItem
    let selected: Bool
    let showFolder: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    let onOpenInNotes: () -> Void

    @State private var hovered = false

    private var statusSymbol: String {
        if note.isLocked { return "lock.fill" }
        if note.hasAttachments { return "paperclip" }
        if note.isRich { return "doc.richtext" }
        return note.isInSync ? "checkmark.circle.fill" : "circle.dashed"
    }

    private var statusColor: Color {
        if note.isLocked { return NotchPalette.warning }
        if note.hasAttachments || note.isRich { return NotchPalette.textSecondary }
        return note.isInSync ? NotchPalette.positive : NotchPalette.textMuted
    }

    var body: some View {
        let showDelete = hovered || selected
        ZStack(alignment: .trailing) {
            Button(action: onSelect) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: statusSymbol)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(statusColor)
                        .padding(.top, 2.5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.titleLine)
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundStyle(.white.opacity(selected ? 1.0 : 0.90))
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Text(note.date, style: .relative)
                                .monospacedDigit()
                            if showFolder, let folder = note.folderName {
                                Text("· \(folder)")
                                    .lineLimit(1)
                            }
                        }
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
                .padding(.leading, 7)
                .padding(.trailing, showDelete ? 26 : 7)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(NotchRowButtonStyle(selected: selected, cornerRadius: 8))

            if showDelete {
                NotchMiniIconButton(
                    symbol: "trash",
                    size: 20,
                    iconSize: 9.5,
                    foreground: NotchPalette.destructiveSoftText,
                    tint: NotchPalette.destructive,
                    help: L("Xoá ghi chú", "Delete note"),
                    action: onDelete
                )
                .padding(.trailing, 4)
                .transition(.opacity)
            }
        }
        .onHover { inside in
            withAnimation(HoverAnim.micro) { hovered = inside }
        }
        .onDisappear { hovered = false }
        .contextMenu {
            Button(note.canEditInline ? L("Sửa ghi chú", "Edit Note") : L("Xem ghi chú", "View Note"), action: onSelect)
            if !note.isLocked {
                Button(L("Sao chép", "Copy")) {
                    ClipboardWatcher.shared?.copyText(note.text, source: L("Super Notch · Ghi chú", "Super Notch · Notes"))
                }
            }
            if note.appleNoteID != nil {
                Button(L("Mở trong Apple Notes", "Open in Apple Notes"), action: onOpenInNotes)
            }
            Divider()
            Button(L("Xoá", "Delete"), role: .destructive, action: onDelete)
        }
    }
}

// MARK: - Giao diện Ghi chú cỡ lớn trong Bảng lớn

struct BigNotesView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var sync = NotesSyncManager.shared
    @FocusState private var editorFocused: Bool

    private var editingNote: NoteItem? {
        guard let id = m.editingNoteID else { return nil }
        return m.notes.first(where: { $0.id == id })
    }

    private var filteredNotes: [NoteItem] {
        let q = m.noteSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return m.notes }
        let normQ = q.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return m.notes.filter { n in
            let hay = (n.text + " " + (n.folderName ?? "")).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            return hay.contains(normQ)
        }
    }

    private var canSaveDraft: Bool {
        let trimmed = m.noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let editing = editingNote {
            guard editing.canEditInline else { return false }
            return trimmed != editing.text.trimmingCharacters(in: .whitespacesAndNewlines) || !editing.isInSync
        }
        return true
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            editorPane
            sidebarPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            NotesSyncManager.shared.setLibraryNotesVisible(true)
        }
        .onDisappear {
            NotesSyncManager.shared.setLibraryNotesVisible(false)
        }
    }

    private var editorPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let editing = editingNote {
                    Image(systemName: editing.isLocked ? "lock.fill" : (editing.hasAttachments ? "paperclip" : (editing.isRich ? "doc.richtext" : "pencil.line")))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(editing.canEditInline ? NotchPalette.accent : NotchPalette.warning)
                    Text(editing.canEditInline ? L("Đang sửa ghi chú", "Editing Note") : L("Chỉ xem ghi chú", "Viewing Note"))
                        .font(.system(size: 12.5, weight: .semibold))
                    if let folder = editing.folderName {
                        Text("· \(folder)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    Text(editing.date, style: .relative)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.42))
                    Spacer(minLength: 4)
                    HStack(spacing: 6) {
                        if !editing.isLocked {
                            NotchMiniIconButton(
                                symbol: "doc.on.doc",
                                size: 26,
                                iconSize: 11,
                                help: L("Sao chép nội dung", "Copy text")
                            ) {
                                ClipboardWatcher.shared?.copyText(m.noteDraft.isEmpty ? editing.text : m.noteDraft, source: L("Super Notch · Ghi chú", "Super Notch · Notes"))
                            }
                        }
                        if editing.appleNoteID != nil {
                            NotchMiniIconButton(
                                symbol: "arrow.up.forward.app",
                                size: 26,
                                iconSize: 11,
                                help: L("Mở trong Apple Notes", "Open in Apple Notes")
                            ) {
                                NotesSyncManager.shared.openInAppleNotes(editing)
                            }
                        }
                        NotchMiniIconButton(
                            symbol: "trash",
                            size: 26,
                            iconSize: 11,
                            foreground: NotchPalette.destructiveSoftText,
                            tint: NotchPalette.destructive,
                            help: L("Xoá ghi chú", "Delete note")
                        ) {
                            NotesSyncManager.shared.delete(editing)
                        }
                        Button(L("+ Ghi chú mới", "+ New Note")) {
                            NotesSyncManager.shared.startNewNote()
                            editorFocused = true
                        }
                        .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
                    }
                    .layoutPriority(1)
                } else {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    Text(L("Ghi chú mới", "New Note"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("· \(NotesSyncManager.shared.activeCreateFolder)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer(minLength: 0)
                }
            }

            if let editing = editingNote, !editing.canEditInline {
                VStack(alignment: .leading, spacing: 10) {
                    Text(editing.titleLine)
                        .font(.system(size: 16, weight: .semibold))
                    Text(
                        editing.isLocked
                            ? L("Ghi chú này được bảo vệ bằng mật khẩu trong Apple Notes. Hãy mở trong Apple Notes để xem hoặc chỉnh sửa.",
                                "This note is password-protected in Apple Notes. Open it in Apple Notes to view or edit.")
                            : (editing.hasAttachments
                                ? L("Ghi chú này có ảnh hoặc tệp đính kèm. Chỉnh sửa bằng văn bản thuần sẽ làm mất tệp đính kèm, vì vậy hãy mở trong Apple Notes để chỉnh sửa.",
                                    "This note contains images or attachments. Editing as plain text would remove attachments, so please open it in Apple Notes to edit.")
                                : L("Ghi chú này có định dạng (danh sách, ảnh, liên kết…). Sửa trong Apple Notes để không mất định dạng.",
                                    "This note has formatting (lists, images, links…). Edit it in Apple Notes to keep it."))
                    )
                    .font(.system(size: 13))
                    .foregroundStyle(NotchPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    if !editing.isLocked && !editing.text.isEmpty {
                        Divider().opacity(0.2)
                        ScrollView {
                            Text(editing.text.replacingOccurrences(of: "\u{FFFC}", with: L("[Tệp đính kèm]", "[Attachment]")))
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.25)))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(NotchPalette.warning.opacity(0.35), lineWidth: 1))
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $m.noteDraft)
                        .font(.system(size: 15))
                        .scrollContentBackground(.hidden)
                        .focused($editorFocused)
                        .padding(10)
                        .onKeyPress(.return, phases: .down) { press in
                            guard press.modifiers.contains(.command) else { return .ignored }
                            NotesSyncManager.shared.saveCurrentDraft()
                            return .handled
                        }
                        .onKeyPress(characters: CharacterSet(charactersIn: "sS"), phases: .down) { press in
                            guard press.modifiers.contains(.command) else { return .ignored }
                            NotesSyncManager.shared.saveCurrentDraft()
                            return .handled
                        }
                    if m.noteDraft.isEmpty {
                        Text(L("Gõ ý tưởng… Enter xuống dòng, ⌘ Enter hoặc ⌘ S để đồng bộ vào Notes",
                               "Type an idea… Enter for a new line, ⌘ Enter or ⌘ S to sync to Notes"))
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.35))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.25)))
                .hoverOutline(cornerRadius: 16)
            }

            HStack(spacing: 8) {
                if sync.pendingDeletion != nil {
                    NoteUndoDeleteRow(fontSize: 12, buttonSize: .regular) {
                        NotesSyncManager.shared.undoDelete()
                    }
                    .layoutPriority(1)
                } else {
                    Text(m.noteStatus ?? L("Đồng bộ hai chiều với Apple Notes · thư mục \(NotesSyncManager.shared.activeCreateFolder)",
                                           "Two-way sync with Apple Notes · \(NotesSyncManager.shared.activeCreateFolder) folder"))
                        .font(.system(size: 12))
                        .foregroundStyle(m.noteNeedsAutomation ? NotchPalette.warning : .white.opacity(0.6))
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    if m.noteNeedsAutomation {
                        Button(L("Mở Tự động hoá", "Open Automation")) {
                            PermissionCenter.shared.openSettings(for: .automation, collapseNotch: false)
                        }
                        .buttonStyle(NotchButtonStyle(.primary, tint: NotchPalette.warning))
                    }
                    if let editing = editingNote, !editing.canEditInline, editing.appleNoteID != nil {
                        Button(L("Mở trong Apple Notes", "Open in Apple Notes")) {
                            NotesSyncManager.shared.openInAppleNotes(editing)
                        }
                        .buttonStyle(NotchButtonStyle(.primary))
                    } else {
                        Button(editingNote != nil ? L("Cập nhật Notes", "Update Notes") : L("Lưu vào Notes", "Save to Notes")) {
                            NotesSyncManager.shared.saveCurrentDraft()
                        }
                        .buttonStyle(NotchButtonStyle(.primary))
                        .disabled(!canSaveDraft)
                    }
                }
                .layoutPriority(1)
            }
        }
    }

    private var sidebarPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(L("Gần đây", "Recent"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text("\(filteredNotes.count)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.45))
                Spacer(minLength: 2)
                NotchFolderMenu(m: m, compact: true, maxLabelChars: 18)
                NotchMiniIconButton(
                    symbol: "arrow.triangle.2.circlepath",
                    size: 24,
                    iconSize: 10.5,
                    foreground: m.notesSyncing ? NotchPalette.accent : .white.opacity(0.85),
                    help: L("Đồng bộ với Apple Notes", "Sync with Apple Notes")
                ) {
                    NotesSyncManager.shared.syncFromNotes(userInitiated: true)
                }
                .disabled(m.notesSyncing)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                TextField(L("Tìm ghi chú…", "Search notes…"), text: $m.noteSearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !m.noteSearch.isEmpty {
                    NotchMiniIconButton(
                        symbol: "xmark",
                        size: 18,
                        iconSize: 8.5,
                        help: L("Xoá tìm kiếm", "Clear search")
                    ) {
                        m.noteSearch = ""
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))

            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(filteredNotes) { n in
                        BigNoteCardRow(
                            note: n,
                            selected: m.editingNoteID == n.id,
                            showFolder: m.notesSyncFolder == NotesSyncManager.allFoldersToken
                        ) {
                            NotesSyncManager.shared.beginEditing(n)
                            if n.canEditInline { editorFocused = true }
                        } onCopy: {
                            ClipboardWatcher.shared?.copyText(n.text, source: L("Super Notch · Ghi chú", "Super Notch · Notes"))
                        } onOpenInNotes: {
                            NotesSyncManager.shared.openInAppleNotes(n)
                        } onDelete: {
                            NotesSyncManager.shared.delete(n)
                        }
                    }
                    if filteredNotes.isEmpty {
                        Text(m.notes.isEmpty
                             ? (m.notesSyncing ? L("Đang đồng bộ với Apple Notes…", "Syncing with Apple Notes…") : L("Chưa có ghi chú nào", "No notes yet"))
                             : L("Không có ghi chú nào khớp", "No matching notes"))
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.45))
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 24)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .frame(width: 300)
    }
}

private struct BigNoteCardRow: View {
    let note: NoteItem
    let selected: Bool
    let showFolder: Bool
    let onSelect: () -> Void
    let onCopy: () -> Void
    let onOpenInNotes: () -> Void
    let onDelete: () -> Void

    @State private var hovered = false

    private var statusSymbol: String {
        if note.isLocked { return "lock.fill" }
        if note.hasAttachments { return "paperclip" }
        if note.isRich { return "doc.richtext" }
        return note.isInSync ? "checkmark.circle.fill" : "circle.dashed"
    }

    private var statusColor: Color {
        if note.isLocked { return NotchPalette.warning }
        if note.hasAttachments || note.isRich { return NotchPalette.textSecondary }
        return note.isInSync ? NotchPalette.positive : NotchPalette.textMuted
    }

    var body: some View {
        let showActions = hovered || selected
        ZStack(alignment: .bottomTrailing) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(note.titleLine)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let preview = note.previewLine {
                        Text(preview)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(2)
                    }
                    HStack(spacing: 5) {
                        Image(systemName: statusSymbol)
                            .foregroundStyle(statusColor)
                        Text(note.date, style: .relative)
                            .monospacedDigit()
                        if showFolder, let folder = note.folderName {
                            Text("· \(folder)")
                                .lineLimit(1)
                        }
                        Spacer(minLength: showActions ? 76 : 0)
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.5))
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(NotchRowButtonStyle(selected: selected, cornerRadius: 12))

            if showActions {
                HStack(spacing: 4) {
                    if !note.isLocked {
                        NotchMiniIconButton(
                            symbol: "doc.on.doc",
                            size: 22,
                            iconSize: 9.5,
                            help: L("Sao chép", "Copy"),
                            action: onCopy
                        )
                    }
                    if note.appleNoteID != nil {
                        NotchMiniIconButton(
                            symbol: "arrow.up.forward.app",
                            size: 22,
                            iconSize: 9.5,
                            help: L("Mở trong Apple Notes", "Open in Apple Notes"),
                            action: onOpenInNotes
                        )
                    }
                    NotchMiniIconButton(
                        symbol: "trash",
                        size: 22,
                        iconSize: 9.5,
                        foreground: NotchPalette.destructiveSoftText,
                        tint: NotchPalette.destructive,
                        help: L("Xoá ghi chú", "Delete note"),
                        action: onDelete
                    )
                }
                .padding(.trailing, 8)
                .padding(.bottom, 7)
                .transition(.opacity)
            }
        }
        .onHover { inside in
            withAnimation(HoverAnim.micro) { hovered = inside }
        }
        .onDisappear { hovered = false }
        .contextMenu {
            Button(note.canEditInline ? L("Sửa ghi chú", "Edit Note") : L("Xem ghi chú", "View Note"), action: onSelect)
            if !note.isLocked {
                Button(L("Sao chép", "Copy"), action: onCopy)
            }
            if note.appleNoteID != nil {
                Button(L("Mở trong Apple Notes", "Open in Apple Notes"), action: onOpenInNotes)
            }
            Divider()
            Button(L("Xoá", "Delete"), role: .destructive, action: onDelete)
        }
    }
}


/// Dòng "Đã xoá ghi chú · Hoàn tác" hiện trong thời gian chờ xoá thật (dùng ở Tai thỏ và Bảng lớn).
struct NoteUndoDeleteRow: View {
    var fontSize: CGFloat = 10.5
    var buttonSize: NotchControlSize = .compact
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash")
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(NotchPalette.destructiveSoftText)
            Text(L("Đã xoá ghi chú", "Note deleted"))
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)
                .fixedSize()
            Button(L("Hoàn tác", "Undo"), action: onUndo)
                .buttonStyle(NotchButtonStyle(.tinted, size: buttonSize))
                .lineLimit(1)
                .fixedSize()
        }
        .transition(.opacity)
    }
}

private struct NotesScheduleHeaderBadge: View {
    @ObservedObject private var calendarStore = CalendarReminderStore.shared

    var body: some View {
        if let next = calendarStore.nextUpcomingMeeting {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                let mins = next.minutesUntilStart(from: ctx.date)
                HStack(spacing: 4) {
                    Image(systemName: next.meetingURL != nil ? "video.fill" : "calendar")
                    Text(mins <= 0 ? L("Đang diễn ra", "Now") : L("Sau \(mins)p", "In \(mins)m"))
                        .monospacedDigit()
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(NotchPalette.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(NotchPalette.accent.opacity(0.18)))
            }
        }
    }
}
