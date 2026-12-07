import AppKit
import CNative
import SwiftUI

@available(macOS 14, *)
@Observable final class Sharing {
  var endpoint = ""
  var message = ""
  var busy = false
  @ObservationIgnored private var process: Process?
  static var executable: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/wx") }
  var running: Bool { !endpoint.isEmpty }
  func stop() {
    if let process, process.isRunning { process.terminate() }
    process = nil
    endpoint = ""
    busy = false
  }
  func start(model: Model, mode: String, bind: String, password: String, folder: String) {
    guard process == nil, !busy else { return }
    message = ""
    busy = true
    let path = model.snapshotOnly ? model.snapshot : model.checkpointPath
    let launch = { [weak self] in
      guard let self else { return }
      let p = Process()
      let output = Pipe()
      let errors = Pipe()
      p.executableURL = Self.executable
      p.arguments =
        ["--index", path, "serve", "--bind", bind, "--protocol", mode]
        + (folder.isEmpty ? [] : ["--share-folder", folder])
      var environment = ProcessInfo.processInfo.environment
      environment["EVERYTHING_PASSWORD"] = password
      p.environment = environment
      p.standardOutput = output
      p.standardError = errors
      self.process = p
      output.fileHandleForReading.readabilityHandler = { [weak self, weak p] handle in
        let data = handle.availableData
        guard !data.isEmpty else {
          handle.readabilityHandler = nil
          return
        }
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(
          in: .whitespacesAndNewlines)
        DispatchQueue.main.async {
          if let p, self?.process === p {
            self?.endpoint = value
            self?.busy = false
          }
        }
      }
      p.terminationHandler = { [weak self] ended in
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        DispatchQueue.main.async {
          guard self?.process === ended else { return }
          self?.process = nil
          self?.endpoint = ""
          self?.busy = false
          if ended.terminationStatus != 0 { self?.message = String(decoding: data, as: UTF8.self) }
        }
      }
      do { try p.run() } catch {
        self.process = nil
        self.busy = false
        self.message = error.localizedDescription
      }
    }
    if model.snapshotOnly {
      launch()
      return
    }
    model.engine.perform({ try decode(cn_checkpoint($0, true)) }) { [weak self] result in
      switch result {
      case .success: launch()
      case .failure(let e):
        self?.busy = false
        self?.message = e.localizedDescription
      }
    }
  }
}

@available(macOS 14, *)
struct SharingView: View {
  @Bindable var model: Model
  @ViewState private var mode = "http"
  @ViewState private var bind = "127.0.0.1:0"
  @ViewState private var secret = ""
  @ViewState private var folder = ""
  var body: some View {
    Form {
      Section("发布当前索引") {
        Picker("协议", selection: $mode) {
          Text("HTTP").tag("http")
          Text("ETP / FTP").tag("etp")
        }.pickerStyle(.segmented)
        TextField("监听地址", text: $bind)
        SecureField("密码", text: $secret, prompt: Text("局域网连接需要设置密码"))
        LabeledContent("下载目录") {
          HStack {
            Text(folder.isEmpty ? "仅允许搜索" : folder).lineLimit(1).truncationMode(.middle)
            Button("选取…") {
              let p = NSOpenPanel()
              p.canChooseDirectories = true
              p.canChooseFiles = false
              if p.runModal() == .OK { folder = p.url?.path ?? "" }
            }
            if !folder.isEmpty { Button("清除") { folder = "" } }
          }
        }
      }.disabled(model.sharing.running || model.sharing.busy)
      Section {
        if model.sharing.running {
          LabeledContent("服务地址", value: model.sharing.endpoint).textSelection(.enabled)
          if !secret.isEmpty { LabeledContent("用户名", value: "everything") }
          Button("停止共享") { model.sharing.stop() }.everythingButtonStyle()
        } else {
          Button("开始共享") {
            model.sharing.start(
              model: model, mode: mode, bind: bind, password: secret, folder: folder)
          }
          .everythingButtonStyle(prominent: true).disabled(
            !model.ready || model.sharing.busy)
        }
        if !model.sharing.message.isEmpty {
          Text(model.sharing.message).foregroundStyle(.red).textSelection(.enabled)
        }
      } footer: {
        Text("默认地址仅本机可访问。端口 0 会自动分配可用端口。服务读取最近保存的索引。").foregroundStyle(.secondary)
      }
    }.formStyle(.grouped).frame(minHeight: 320)
  }
}

@available(macOS 14, *)
struct RemoteCatalogView: View {
  let model: Model
  @Environment(\.dismiss) private var dismiss
  @ViewState private var address = "127.0.0.1:21"
  @ViewState private var user = "anonymous"
  @ViewState private var secret = ""
  @ViewState private var query = ""
  @ViewState private var limit = 1000
  @ViewState private var transfer: Process?
  private var working: Bool { transfer != nil }
  @ViewState private var error = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("从 ETP 获取文件清单", systemImage: "externaldrive.connected.to.line.below").font(
        BrandType.panel)
      Form {
        TextField("服务器", text: $address)
        TextField("用户名", text: $user)
        SecureField("密码", text: $secret)
        TextField("远程搜索", text: $query)
        TextField("最多获取", value: $limit, format: .number)
      }.textFieldStyle(.roundedBorder).disabled(working)
      if !error.isEmpty { Text(error).foregroundStyle(.red).textSelection(.enabled) }
      HStack {
        if working { ProgressView().controlSize(.small) }
        Spacer()
        Button(working ? "取消获取" : "关闭") { cancel(); dismiss() }.everythingButtonStyle().keyboardShortcut(.cancelAction)
        Button("获取清单") { download() }.everythingButtonStyle(prominent: true)
          .keyboardShortcut(.defaultAction).disabled(working || address.isEmpty || !(1...1_000_000).contains(limit))
      }
    }.padding(22).frame(width: 420).onDisappear { cancel() }
  }
  private func cancel() {
    if let transfer, transfer.isRunning { transfer.terminate() }
    transfer = nil
  }
  private func download() {
    guard !working else { return }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("Everything-" + UUID().uuidString + ".efu")
    let child = Process()
    let errors = Pipe()
    do {
      try Data().write(to: url, options: .withoutOverwriting)
      let file = try FileHandle(forWritingTo: url)
      defer { try? file.close() }
      child.executableURL = Sharing.executable
      child.arguments = ["remote", address, query, "--user", user, "--limit", String(limit)]
      child.standardOutput = file
      child.standardError = errors
      var env = ProcessInfo.processInfo.environment
      env["EVERYTHING_PASSWORD"] = secret
      child.environment = env
      try child.run()
      transfer = child
      error = ""
    } catch {
      try? FileManager.default.removeItem(at: url)
      self.error = error.localizedDescription
      return
    }
    Task {
      let message = await Task.detached(priority: .utility) {
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        child.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
      }.value
      guard transfer === child else { try? FileManager.default.removeItem(at: url); return }
      transfer = nil
      if child.terminationStatus == 0 {
        model.temporaryCatalogs.append(url)
        model.openSnapshot(url)
        dismiss()
      } else {
        try? FileManager.default.removeItem(at: url)
        error = message.isEmpty ? "无法获取清单" : message
      }
    }
  }
}
