import AppKit
import CNative
import SwiftUI

@available(macOS 14, *)
@Observable final class Sharing {
  // The Settings window can be closed while the service continues to run.
  // Keep the published scope, never the password, for the next presentation.
  struct Publication {
    let id = UUID()
    let mode: String
    let bind: String
    let folder: String
    let hasPassword: Bool
  }
  private(set) var publication: Publication?
  var endpoint = ""
  var message = ""
  var busy: Bool { publication != nil && !running }
  @ObservationIgnored private var process: Process?
  static var executable: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/wx") }
  var running: Bool { !endpoint.isEmpty }
  func stop() {
    if let process, process.isRunning { process.terminate() }
    process = nil
    endpoint = ""
    publication = nil
  }
  func start(model: Model, mode: String, bind: String, password: String, folder: String) {
    guard process == nil, publication == nil else { return }
    message = ""
    let pending = Publication(mode: mode, bind: bind, folder: folder, hasPassword: !password.isEmpty)
    publication = pending
    let path = model.snapshotOnly ? model.snapshot : model.checkpointPath
    let launch = { [weak self] in
      guard let self, self.publication?.id == pending.id else { return }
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
          }
        }
      }
      p.terminationHandler = { [weak self] ended in
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        DispatchQueue.main.async {
          guard self?.process === ended else { return }
          self?.process = nil
          self?.endpoint = ""
          self?.publication = nil
          if ended.terminationStatus != 0 { self?.message = String(decoding: data, as: UTF8.self) }
        }
      }
      do { try p.run() } catch {
        self.process = nil
        self.publication = nil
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
        guard self?.publication?.id == pending.id else { return }
        self?.publication = nil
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
    let service = model.sharing
    let active = service.publication
    let protocolName = active?.mode ?? mode
    let directory = active?.folder ?? folder
    let passwordPrompt = active.map { $0.hasPassword ? "已设置密码" : "未设置密码" } ?? "局域网连接需要设置密码"
    return SettingsPane {
      SettingsSection("发布当前索引", note: "默认仅允许本机连接。端口 0 会自动分配可用端口。") {
        LabeledContent("协议") {
          EverythingSegments("协议", selection: active.map { .constant($0.mode) } ?? $mode,
            options: [("http", "HTTP"), ("etp", "ETP / FTP")])
            .frame(width: 220)
        }
        Divider()
        LabeledContent("监听地址") {
          TextField("监听地址", text: active.map { .constant($0.bind) } ?? $bind)
            .labelsHidden().everythingFieldStyle().frame(width: 276)
            .accessibilityIdentifier("sharing-address")
        }
        LabeledContent("密码") {
          SecureField("密码", text: $secret, prompt: Text(passwordPrompt))
            .labelsHidden().everythingFieldStyle().frame(width: 276)
            .accessibilityIdentifier("sharing-password")
        }
        Divider()
        LabeledContent("下载目录") {
          HStack(spacing: 8) {
            Text(directory.isEmpty ? "仅允许搜索" : directory)
              .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
              .help(directory.isEmpty ? "未指定目录时不提供下载" : directory)
            Button("选取…") {
              chooseSettingsPath(initial: folder) { folder = $0 }
            }
            .everythingButtonStyle().controlSize(.large).fixedSize().accessibilityLabel("选取下载目录")
            .accessibilityIdentifier("sharing-choose-folder")
            if !directory.isEmpty {
              Button("清除") { folder = "" }
                .everythingButtonStyle().controlSize(.large).fixedSize().accessibilityLabel("清除下载目录")
            }
          }
        }
      }
      .disabled(active != nil)
      SettingsSection("连接方式", note: "下载目录只限制文件下载，搜索范围仍为最近保存的整个索引。请仅在可信网络中使用。") {
        HStack(spacing: 10) {
          if service.busy {
            ProgressView().controlSize(.small)
            Text("正在准备共享…").foregroundStyle(.secondary)
          } else {
            Text(protocolName == "http" ? "在浏览器中打开服务地址。" : "通过 ETP 或 FTP 客户端连接。")
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 0)
          if active != nil {
            Button(service.busy ? "取消" : "停止共享") { service.stop() }
              .everythingButtonStyle().controlSize(.large)
          } else {
            Button("开始共享") {
              service.start(model: model, mode: mode, bind: bind, password: secret, folder: folder)
            }
            .everythingButtonStyle(prominent: true).controlSize(.large)
            .disabled(!model.ready)
          }
        }
        if service.running {
          Divider()
          LabeledContent("服务地址", value: service.endpoint).textSelection(.enabled)
          if active?.hasPassword == true {
            LabeledContent("用户名", value: "everything").textSelection(.enabled)
          }
        }
        if !service.message.isEmpty {
          Text(service.message).foregroundStyle(.red).textSelection(.enabled)
        }
      }
    }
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
      ControlGlassGroup {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
          GridRow {
            Text("服务器")
            TextField("服务器", text: $address).labelsHidden().everythingFieldStyle()
          }
          GridRow {
            Text("用户名")
            TextField("用户名", text: $user).labelsHidden().everythingFieldStyle()
          }
          GridRow {
            Text("密码")
            SecureField("密码", text: $secret).labelsHidden().everythingFieldStyle()
          }
          GridRow {
            Text("远程搜索")
            TextField("远程搜索", text: $query).labelsHidden().everythingFieldStyle()
          }
          GridRow {
            Text("最多获取")
            TextField("最多获取", value: $limit, format: .number).labelsHidden().everythingFieldStyle()
          }
        }
      }.disabled(working)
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
