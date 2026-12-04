import CryptoKit
import Foundation

/// A fixed data directory, or one independently installable package per child directory.
/// Markers identify the on-disk format. Directories reached through links are never claimed.
enum DataCatalog {
  struct Rule {
    let path: String
    let name: String
    let markers: [String]
    var children = false
    var consumers: [String] = []

    static let dependentsPrefix = " Local installation receipts list these dependents: "

    var scopeNote: String {
      if path == "~/.lmstudio/extensions/backends" {
        return
          "Includes installed backends and their shared MLX, Python, and Torch runtimes. Quit LM Studio and stop local inference servers before offloading."
      }
      if path == "~/Library/Android/sdk" {
        return
          "Shared SDK for Android Studio, Unity, and command-line builds. Projects can use it through their configured SDK path."
      }
      if path.contains("/Cellar/") {
        return
          "This Homebrew keg uses a fixed version path. Stop any linked commands or dependent applications before offloading. Reinstalling or upgrading the formula may occupy the restore path."
      }
      return "Standalone data package identified by " + markers.joined(separator: " and ")
        + ". Restores to its original path."
    }
  }
  static let support = "~/Library/Application Support/"
  static let rules: [Rule] = [
    Rule(
      path: support + "CrossOver/Bottles", name: "CrossOver bottle",
      markers: ["cxbottle.conf", "drive_c", "system.reg"], children: true,
      consumers: ["com.codeweavers.CrossOver"]),
    Rule(
      path: support + "Claude/vm_bundles/claudevm.bundle", name: "Claude · Virtual machine",
      markers: ["rootfs.img", "vmlinuz"], consumers: ["com.anthropic.claudefordesktop"]),
    Rule(
      path: support + "com.gamemac.www/wine-engine/containers", name: "GameHub · Wine environments",
      markers: ["base_containers", "virtual_containers", "wine_installations"],
      consumers: ["com.gamemac.www"]),
    Rule(
      path: support + "anythingllm-desktop/storage/models", name: "AnythingLLM · Models",
      markers: ["ollama/blobs", "ollama/manifests"], consumers: ["com.anythingllm"]),
    Rule(
      path: support + "FluidAudio/Models", name: "FluidAudio model",
      markers: ["Encoder.mlmodelc", "config.json"], children: true),
    Rule(
      path: support + "MathWorks/ServiceHost", name: "MathWorks Service Host",
      markers: ["MathWorksServiceHost.app/Contents/Info.plist"], children: true,
      consumers: ["com.mathworks.matlab"]),
    Rule(
      path: support + "Cursor/User/globalStorage/anysphere.cursor-agent-worker/agent-cli",
      name: "Cursor · Agent runtime", markers: [".local/bin", ".local/share"],
      consumers: ["com.todesktop.230313mzl4w4u92"]),
    Rule(path: "~/.ollama/models", name: "Ollama · Models", markers: ["blobs", "manifests"]),
    Rule(
      path: "~/.lmstudio/extensions/backends",
      name: "LM Studio · Inference runtimes and libraries", markers: ["vendor/_amphibian"],
      consumers: ["ai.elementlabs.lmstudio"]),
    Rule(
      path: "~/.rustup/toolchains", name: "Rust toolchain",
      markers: ["bin/rustc", "lib/rustlib/components"], children: true),
    Rule(
      path: "~/miniconda3/envs", name: "Conda environment", markers: ["conda-meta/history"],
      children: true),
    Rule(path: "~/.nvm/versions/node", name: "Node.js", markers: ["bin/node"], children: true),
    Rule(
      path: "~/Library/MetaXR/MetaXrSimulator", name: "Meta XR Simulator",
      markers: ["meta_openxr_simulator.json"], children: true),
    Rule(
      path: support + "Claude/claude-code-vm", name: "Claude Code · VM runtime",
      markers: ["claude", ".verified"], children: true,
      consumers: ["com.anthropic.claudefordesktop"]),
    Rule(
      path: "~/Library/Python", name: "Python · User packages",
      markers: ["lib/python/site-packages"], children: true),
    Rule(
      path: "~/Library/Android/sdk", name: "Android SDK · Shared installation",
      markers: ["platform-tools/adb", "platforms"],
      consumers: ["com.google.android.studio", "com.unity3d.UnityEditor5.x"]),
    Rule(
      path: "~/Library/Containers/com.docker.docker/Data/vms/0/data",
      name: "Docker · Virtual disk", markers: ["Docker.raw"],
      consumers: ["com.docker.docker"]),
    Rule(
      path: "~/Library/TinyTeX", name: "TinyTeX", markers: ["tlpkg/texlive.tlpdb", "texmf-dist"]),
    Rule(
      path: "~/comfy-venv", name: "ComfyUI · Python environment",
      markers: ["pyvenv.cfg", "bin/activate"]),
    Rule(
      path: "~/comfy/ComfyUI/venv", name: "ComfyUI · Project environment",
      markers: ["pyvenv.cfg", "bin/activate"]),
    Rule(
      path: "~/.hermes/hermes-agent/venv", name: "Hermes · Python environment",
      markers: ["pyvenv.cfg", "bin/activate"]),
    Rule(
      path: "~/.vscode/extensions", name: "Visual Studio Code · Extensions",
      markers: ["extensions.json"], consumers: ["com.microsoft.VSCode"]),
    Rule(
      path: "~/.cursor/extensions", name: "Cursor · Extensions", markers: ["extensions.json"],
      consumers: ["com.todesktop.230313mzl4w4u92"]),
    Rule(
      path: "~/.antigravity/extensions", name: "Antigravity · Extensions",
      markers: ["extensions.json"], consumers: ["com.google.antigravity"]),
    Rule(
      path: "~/.antigravity-ide/extensions", name: "Antigravity IDE · Extensions",
      markers: ["extensions.json"], consumers: ["com.google.antigravity-ide"]),
  ]
  // Large developer tools may be shared by independent projects. Each installed version
  // is a separate package, and the Homebrew links keep referring to the original path.
  static let homebrewTools = ["llvm", "mingw-w64", "ghidra", "qemu", "openjdk@25", "pandoc"]
  static let homebrewRules = ["/opt/homebrew", "/usr/local"].flatMap { prefix in
    homebrewTools.map { tool in
      Rule(
        path: prefix + "/Cellar/" + tool, name: "Homebrew · " + tool,
        markers: ["INSTALL_RECEIPT.json", ".brew/" + tool + ".rb"], children: true)
    }
  }

  static func url(_ path: String, home: URL) -> URL {
    path.hasPrefix("~/")
      ? home.appendingPathComponent(String(path.dropFirst(2))) : URL(fileURLWithPath: path)
  }
  static func permits(_ path: URL, home: URL) -> Bool {
    (rules + homebrewRules).contains { rule in
      let base = url(rule.path, home: home).path
      return rule.children ? path.deletingLastPathComponent().path == base : path.path == base
    }
  }

  static func identifier(for path: String) -> String {
    "data-" + hex(SHA256.hash(data: Data(path.utf8))).prefix(24)
  }

  static func installed(home: URL = fm.homeDirectoryForCurrentUser) -> [Recipe] {
    var recipes = [Recipe]()
    var brewConsumers: [String: [String: Set<String>]] = [:]
    for rule in rules + homebrewRules {
      let base = url(rule.path, home: home)
      guard (try? ensureDirectory(base)) != nil else { continue }
      let candidates =
        rule.children
        ? (try? fm.contentsOfDirectory(
          at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        : [base]
      for path in candidates {
        guard (try? ensureDirectory(path)) != nil, (try? Place.detect(path)) == .internalDisk,
          rule.markers.allSatisfy({ marker in
            let file = path.appendingPathComponent(marker)
            return file.resolvingSymlinksInPath().path.hasPrefix(path.path + "/")
              && fm.fileExists(atPath: file.path)
          })
        else { continue }
        let relative = rule.children ? rule.path + "/" + path.lastPathComponent : rule.path
        var recipe = Recipe(
          id: identifier(for: relative),
          title: rule.name + (rule.children ? " · " + path.lastPathComponent : ""),
          components: [relative], archives: [.externalDisk, .nas, .internalDisk],
          externalInstall: false, closeApps: rule.consumers)
        recipe.scopeNote = rule.scopeNote
        if rule.path.contains("/Cellar/") {
          let cellar = base.deletingLastPathComponent()
          if brewConsumers[cellar.path] == nil {
            brewConsumers[cellar.path] = installedConsumers(in: cellar)
          }
          let users = brewConsumers[cellar.path]?[base.lastPathComponent]?.sorted() ?? []
          if !users.isEmpty {
            recipe.scopeNote? +=
              Rule.dependentsPrefix + users.joined(separator: ", ")
              + "."
          }
        }
        recipes.append(recipe)
      }
    }
    return recipes
  }

  private static func installedConsumers(in cellar: URL) -> [String: Set<String>] {
    struct Receipt: Decodable {
      struct Dependency: Decodable { let full_name: String }
      let runtime_dependencies: [Dependency]
    }
    var result: [String: Set<String>] = [:]
    for formula in (try? fm.contentsOfDirectory(at: cellar, includingPropertiesForKeys: nil)) ?? []
    {
      for keg in (try? fm.contentsOfDirectory(at: formula, includingPropertiesForKeys: nil)) ?? [] {
        guard let data = try? Data(contentsOf: keg.appendingPathComponent("INSTALL_RECEIPT.json")),
          let receipt = try? JSONDecoder().decode(Receipt.self, from: data)
        else { continue }
        for dependency in receipt.runtime_dependencies {
          result[dependency.full_name, default: []].insert(formula.lastPathComponent)
        }
      }
    }
    return result
  }
}
