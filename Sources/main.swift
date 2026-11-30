import Cocoa
import WebKit

// Kanban Center: al abrirse prepara y arranca su servidor (Python, solo en 127.0.0.1) y muestra el tablero.
// Al cerrarse apaga el servidor que arrancó. Si ya había un servidor del tablero en el puerto, lo usa tal cual.

let entorno = ProcessInfo.processInfo.environment
let casa = entorno["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
let datos: String = {
    if let d = entorno["TABLERO_DIR"], !d.isEmpty { return (d as NSString).expandingTildeInPath }
    return (casa as NSString).appendingPathComponent(".kanban-center")
}()
let recursos = Bundle.main.resourcePath ?? "."
let pythonVenv = datos + "/.venv/bin/python"
let archivoLog = datos + "/servidor.log"

func corta(_ ruta: String) -> String {
    ruta.hasPrefix(casa + "/") ? "~" + ruta.dropFirst(casa.count) : ruta
}

/// Puertos a probar, en orden: "puerto" y "puerto_alterno" de config.json (TABLERO_PUERTO manda sobre "puerto").
func puertosConfigurados() -> [Int] {
    var puerto = 4791
    var alterno: Int?
    if let d = FileManager.default.contents(atPath: datos + "/config.json"),
       let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
        puerto = (j["puerto"] as? Int) ?? puerto
        alterno = j["puerto_alterno"] as? Int
    }
    if let p = entorno["TABLERO_PUERTO"].flatMap({ Int($0) }) { puerto = p }
    let otro = alterno ?? puerto + 1
    return otro == puerto ? [puerto] : [puerto, otro]
}

let estiloTablero = """
<style id="kanban-center">
.col{order:6}
.col[data-c=por_hacer]{order:1}.col[data-c=bloqueado]{order:2}.col[data-c=en_curso]{order:3}.col[data-c=esperando]{order:4}.col[data-c=hecho]{order:5}
.card{box-shadow:none}
:root{--bg:#f7f7f7;--card:#ffffff;--ink:#161616;--muted:#6b6b6b;--line:#dadada}
html,body{background:var(--bg)}
.f,input{background:var(--card);color:var(--ink)}
.f.on{color:#fff}.f.on:not([style]){color:var(--bg)}
.col{background:color-mix(in srgb,var(--ink) 3%,var(--bg))}
.col[data-c=bloqueado]{background:color-mix(in srgb,#dc2626 7%,var(--bg));border-color:color-mix(in srgb,#dc2626 45%,var(--bg))}
.bloq{background:color-mix(in srgb,#dc2626 12%,var(--card))}
.inv{background:color-mix(in srgb,#d97706 12%,var(--card))}
.plata{background:color-mix(in srgb,#16a34a 12%,var(--card))}
.pm{background:var(--ink);color:var(--bg)}
@media (prefers-color-scheme: dark){
:root{--bg:#1a1a1a;--card:#242424;--ink:#f2f2f2;--muted:#a3a3a3;--line:#3a3a3a;color-scheme:dark}
.col{background:color-mix(in srgb,var(--ink) 5%,var(--bg))}
.col[data-c=bloqueado]{background:color-mix(in srgb,#dc2626 12%,var(--bg))}
.bloq{background:color-mix(in srgb,#dc2626 20%,var(--card))}
.inv{background:color-mix(in srgb,#d97706 20%,var(--card))}
.plata{background:color-mix(in srgb,#16a34a 20%,var(--card))}
.dest{color:#fca5a5}.conf{color:#fbbf24}
}
</style>
"""

let estiloPanel = """
<style>
:root{color-scheme:light dark;--bg:#f7f7f7;--card:#fff;--ink:#161616;--muted:#6b6b6b;--line:#dadada;--ok:#15803d;--mal:#b91c1c;--aviso:#b45309}
@media (prefers-color-scheme: dark){:root{--bg:#1a1a1a;--card:#242424;--ink:#f2f2f2;--muted:#a3a3a3;--line:#3a3a3a;--ok:#4ade80;--mal:#f87171;--aviso:#fbbf24}}
*{box-sizing:border-box}body{margin:0;padding:28px 32px;background:var(--bg);color:var(--ink);font:14px/1.5 -apple-system,BlinkMacSystemFont,system-ui,sans-serif}
h1{font-size:22px;font-weight:600;margin:0 0 4px}h2{font-size:15px;margin:0 0 6px}
.sub{color:var(--muted);margin:0 0 20px}
.box{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px 18px;margin-bottom:14px}
.ok{color:var(--ok);font-weight:600}.mal{color:var(--mal);font-weight:600}.aviso{color:var(--aviso);font-weight:600}
code{font:12.5px ui-monospace,SFMono-Regular,Menlo,monospace;background:color-mix(in srgb,var(--ink) 7%,transparent);padding:2px 6px;border-radius:6px}
pre{font:12px ui-monospace,SFMono-Regular,Menlo,monospace;background:color-mix(in srgb,var(--ink) 6%,transparent);padding:10px;border-radius:8px;white-space:pre-wrap;max-height:220px;overflow:auto}
ol{margin:8px 0 0;padding-left:20px}li{margin:3px 0}
button{font:inherit;font-size:13px;border:1px solid var(--line);background:var(--bg);color:var(--ink);border-radius:8px;padding:5px 12px;cursor:pointer;margin:8px 8px 0 0}
button:hover{border-color:var(--ink)}
.nota{color:var(--muted);font-size:12.5px;margin-top:8px}
.medio{max-width:720px;margin:60px auto}
.giro{width:26px;height:26px;border-radius:50%;border:3px solid var(--line);border-top-color:#7c3aed;animation:g .9s linear infinite;margin-bottom:14px}
@keyframes g{to{transform:rotate(360deg)}}
</style>
"""

func escapar(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
}

func correr(_ ruta: String, _ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: ruta)
    p.arguments = args
    let salida = Pipe()
    p.standardOutput = salida
    p.standardError = Pipe()
    do { try p.run() } catch { return (-1, "") }
    let datos = salida.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(data: datos, encoding: .utf8) ?? "")
}

final class Acumulador: @unchecked Sendable {
    private let candado = NSLock()
    private var texto = ""
    func sumar(_ s: String) { candado.lock(); texto += s; candado.unlock() }
    var todo: String { candado.lock(); defer { candado.unlock() }; return texto }
}

/// Corre un script en segundo plano; `linea` recibe la última línea de salida a medida que llega.
func correrEnFondo(_ args: [String], extra: [String: String] = [:],
                   linea: @escaping (String) -> Void = { _ in }, fin: @escaping (Int32, String) -> Void) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = args
    p.environment = entorno.merging(extra.merging(["PYTHONDONTWRITEBYTECODE": "1"]) { a, _ in a }) { _, b in b }
    let tubo = Pipe()
    p.standardOutput = tubo
    p.standardError = tubo
    let salida = Acumulador()
    tubo.fileHandleForReading.readabilityHandler = { h in
        let d = h.availableData
        guard !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
        salida.sumar(s)
        if let ultima = s.split(separator: "\n").last.map(String.init) { DispatchQueue.main.async { linea(ultima) } }
    }
    p.terminationHandler = { pr in
        let codigo = pr.terminationStatus
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            tubo.fileHandleForReading.readabilityHandler = nil
            fin(codigo, salida.todo)
        }
    }
    do { try p.run() } catch { fin(-1, error.localizedDescription) }
}

func tokenMCP() -> String? {
    let (codigo, texto) = correr("/usr/bin/security", ["find-generic-password", "-s", "kanban-center-mcp", "-a", "kanban-center", "-w"])
    let t = texto.trimmingCharacters(in: .whitespacesAndNewlines)
    return codigo == 0 && !t.isEmpty ? t : nil
}

func pedir(_ req: URLRequest, _ listo: @escaping (Data?, HTTPURLResponse?, Error?) -> Void) {
    URLSession.shared.dataTask(with: req) { d, r, e in
        DispatchQueue.main.async { listo(d, r as? HTTPURLResponse, e) }
    }.resume()
}

enum Sondeo { case tablero, libre, ocupado }

/// ¿Qué hay en el puerto? Un servidor del tablero, nada, u otro programa.
func sondear(_ puerto: Int, _ listo: @escaping (Sondeo) -> Void) {
    var req = URLRequest(url: URL(string: "http://127.0.0.1:\(puerto)/salud")!)
    req.timeoutInterval = 2
    req.cachePolicy = .reloadIgnoringLocalCacheData
    pedir(req) { d, r, e in
        if let d, r?.statusCode == 200, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           j["ok"] as? Bool == true, j["tarjetas"] != nil {
            listo(.tablero)
        } else if let e = e as? URLError, e.code == .cannotConnectToHost {
            listo(.libre)
        } else {
            listo(.ocupado)
        }
    }
}

final class Navegacion: NSObject, WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .other || action.request.url?.scheme == "about" {
            decisionHandler(.allow)
            return
        }
        if let url = action.request.url, ["http", "https"].contains(url.scheme ?? "") { NSWorkspace.shared.open(url) }
        decisionHandler(.cancel)
    }
}

final class App: NSObject, NSApplicationDelegate, NSToolbarDelegate, WKScriptMessageHandler, NSWindowDelegate {
    var ventana: NSWindow!
    var web: WKWebView!
    var panel: NSWindow?
    var panelWeb: WKWebView?
    let navegacion = Navegacion()
    let indicador = NSTextField(labelWithString: "Preparando…")
    var mostrado: String?
    var reloj: Timer?

    var puerto = 4791
    var servidor: Process?
    var propio = false          // true si esta app arrancó el servidor (y por tanto lo apaga al salir)
    var listo = false
    var saliendo = false
    var estadoMCP: String?      // "ok:…" o "mal:…"
    var salidaConectar: String?

    var base: String { "http://127.0.0.1:\(puerto)" }
    var mcpURL: String { "\(base)/mcp" }

    // MARK: arranque

    func applicationDidFinishLaunching(_ n: Notification) {
        construirMenu()
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "kc")
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = navegacion
        web.setValue(false, forKey: "drawsBackground")
        ventana = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 860),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        ventana.title = "Kanban Center"
        ventana.contentView = web
        ventana.minSize = NSSize(width: 720, height: 480)
        ventana.delegate = self
        let barra = NSToolbar(identifier: "kanban-center")
        barra.delegate = self
        barra.displayMode = .iconAndLabel
        ventana.toolbar = barra
        ventana.toolbarStyle = .unified
        ventana.center()
        ventana.setFrameAutosaveName("KanbanCenter")
        ventana.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        iniciar()
        reloj = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            guard let self, self.listo else { return }
            self.cargar(forzar: false)
            self.revisarMCP()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.listo else { return }
            self.cargar(forzar: false)
            self.revisarMCP()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }

    /// Prepara (entorno de Python, dependencias, token, tablero de ejemplo) y luego elige puerto.
    func iniciar() {
        if let s = servidor, s.isRunning { esperarListo(intento: 0); return }
        listo = false
        let primeraVez = !FileManager.default.isExecutableFile(atPath: pythonVenv)
        mostrar(paginaPreparando(primeraVez: primeraVez))
        pintarIndicador()
        correrEnFondo([recursos + "/arrancar_servidor.sh", "--preparar"], extra: ["TABLERO_DIR": datos], linea: { [weak self] l in
            let js = "var e=document.getElementById('paso');if(e)e.textContent=\(self?.jsTexto(l) ?? "''")"
            self?.web.evaluateJavaScript(js, completionHandler: nil)
        }, fin: { [weak self] codigo, salida in
            guard let self else { return }
            if codigo != 0 {
                self.mostrar(self.paginaError("No pude preparar el servidor del tablero", salida))
                return
            }
            self.elegirPuerto(puertosConfigurados(), ocupados: [])
        })
    }

    func elegirPuerto(_ quedan: [Int], ocupados: [Int]) {
        guard let p = quedan.first else {
            let lista = ocupados.map(String.init).joined(separator: " y ")
            mostrar(paginaError("Los puertos \(lista) están ocupados por otros programas",
                                "Elige otro puerto libre en \"puerto_alterno\" de \(corta(datos))/config.json y pulsa Reintentar."))
            return
        }
        sondear(p) { [weak self] r in
            guard let self else { return }
            switch r {
            case .tablero:   // ya hay un servidor del tablero: lo usamos y no lo apagamos al salir
                self.puerto = p; self.propio = false
                self.guardarPuerto()
                self.esperarListo(intento: 0)
            case .libre:
                self.arrancarServidor(p)
            case .ocupado:
                self.elegirPuerto(Array(quedan.dropFirst()), ocupados: ocupados + [p])
            }
        }
    }

    func guardarPuerto() {
        try? "\(puerto)\n".write(toFile: datos + "/puerto_actual", atomically: true, encoding: .utf8)
    }

    func arrancarServidor(_ p: Int) {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: archivoLog), (attrs[.size] as? Int ?? 0) > 2_000_000 {
            try? fm.removeItem(atPath: archivoLog)
        }
        if !fm.fileExists(atPath: archivoLog) { fm.createFile(atPath: archivoLog, contents: nil) }
        let log = FileHandle(forWritingAtPath: archivoLog)
        log?.seekToEndOfFile()
        let pr = Process()
        pr.executableURL = URL(fileURLWithPath: pythonVenv)
        pr.arguments = [recursos + "/servidor/servidor.py"]
        pr.currentDirectoryURL = URL(fileURLWithPath: datos)
        pr.environment = entorno.merging([
            "TABLERO_DIR": datos, "TABLERO_PUERTO": String(p), "TABLERO_PADRE": String(getpid()),
            "PYTHONDONTWRITEBYTECODE": "1", "PYTHONUNBUFFERED": "1",
        ]) { _, b in b }
        if let log { pr.standardOutput = log; pr.standardError = log }
        pr.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.servidorTermino() } }
        do { try pr.run() } catch {
            mostrar(paginaError("No pude arrancar el servidor", error.localizedDescription))
            return
        }
        servidor = pr; propio = true; puerto = p
        guardarPuerto()
        esperarListo(intento: 0)
    }

    func esperarListo(intento: Int) {
        sondear(puerto) { [weak self] r in
            guard let self else { return }
            if r == .tablero {
                self.listo = true
                self.cargar(forzar: true)
                self.revisarMCP()
            } else if self.propio && self.servidor?.isRunning != true {
                return   // servidorTermino() ya muestra el error
            } else if intento < 120 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.esperarListo(intento: intento + 1) }
            } else {
                self.mostrar(self.paginaError("El servidor no respondió a tiempo", self.colaLog()))
            }
        }
    }

    func servidorTermino() {
        guard !saliendo, propio else { return }
        listo = false
        estadoMCP = nil
        pintarIndicador()
        mostrar(paginaError("El servidor del tablero se detuvo", colaLog()))
    }

    func colaLog() -> String {
        let texto = (try? String(contentsOfFile: archivoLog, encoding: .utf8)) ?? ""
        return texto.split(separator: "\n").suffix(15).joined(separator: "\n")
    }

    /// Al cerrar: apaga de forma ordenada (SIGTERM) el servidor que arrancó esta app.
    func applicationWillTerminate(_ n: Notification) {
        saliendo = true
        guard propio, let s = servidor, s.isRunning else { return }
        s.terminate()
        let limite = Date().addingTimeInterval(6)
        while s.isRunning && Date() < limite { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        if s.isRunning { kill(s.processIdentifier, SIGKILL) }
    }

    // MARK: menú y barra

    func construirMenu() {
        let menu = NSMenu()
        let app = NSMenuItem(); let m1 = NSMenu()
        m1.addItem(withTitle: "Acerca de Kanban Center", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        m1.addItem(.separator())
        m1.addItem(withTitle: "Ocultar Kanban Center", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        m1.addItem(withTitle: "Salir de Kanban Center", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = m1; menu.addItem(app)
        let editar = NSMenuItem(); let m2 = NSMenu(title: "Edición")
        m2.addItem(withTitle: "Deshacer", action: Selector(("undo:")), keyEquivalent: "z")
        m2.addItem(.separator())
        m2.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        m2.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        m2.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        m2.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editar.submenu = m2; menu.addItem(editar)
        let ver = NSMenuItem(); let m3 = NSMenu(title: "Tablero")
        m3.addItem(withTitle: "Refrescar", action: #selector(refrescar), keyEquivalent: "r")
        m3.addItem(withTitle: "Conexiones (Claude y otros clientes MCP)…", action: #selector(abrirConexiones), keyEquivalent: "k")
        m3.addItem(withTitle: "Abrir carpeta de datos", action: #selector(abrirDatos), keyEquivalent: "")
        ver.submenu = m3; menu.addItem(ver)
        let ventanaMenu = NSMenuItem(); let m4 = NSMenu(title: "Ventana")
        m4.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        m4.addItem(withTitle: "Cerrar", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        ventanaMenu.submenu = m4; menu.addItem(ventanaMenu)
        NSApp.mainMenu = menu
        NSApp.windowsMenu = m4
    }

    func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .init("estado"), .init("refrescar"), .init("conexiones")]
    }
    func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .init("estado"), .init("conexiones"), .init("refrescar")]
    }
    func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar f: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id.rawValue {
        case "estado":
            indicador.font = .systemFont(ofSize: 12, weight: .medium)
            indicador.toolTip = "Estado del servidor y del MCP (clic en Conexiones para el detalle)"
            item.view = indicador
            item.label = "MCP"
            return item
        case "refrescar":
            item.label = "Refrescar"; item.toolTip = "Volver a leer el tablero (⌘R)"
            item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refrescar")
            item.action = #selector(refrescar)
        default:
            item.label = "Conexiones"; item.toolTip = "Conectar el tablero a Claude y a otros clientes MCP (⌘K)"
            item.image = NSImage(systemSymbolName: "point.3.connected.trianglepath.dotted", accessibilityDescription: "Conexiones")
            item.action = #selector(abrirConexiones)
        }
        item.target = self
        item.isBordered = true
        return item
    }

    @objc func refrescar() {
        if listo { cargar(forzar: true); revisarMCP() } else { iniciar() }
    }

    @objc func abrirDatos() { NSWorkspace.shared.open(URL(fileURLWithPath: datos)) }

    // MARK: tablero

    func mostrar(_ html: String) {
        mostrado = nil
        web.loadHTMLString(html, baseURL: nil)
    }

    func jsTexto(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        return "\(String(data: d, encoding: .utf8) ?? "[\"\"]")[0]"
    }

    func cargar(forzar: Bool) {
        var req = URLRequest(url: URL(string: "\(base)/")!)
        req.timeoutInterval = 5
        req.cachePolicy = .reloadIgnoringLocalCacheData
        pedir(req) { [weak self] datos, resp, error in
            guard let self else { return }
            if let datos, let resp, resp.statusCode == 200, let html = String(data: datos, encoding: .utf8) {
                if forzar || html != self.mostrado {
                    self.mostrado = html
                    self.web.loadHTMLString(html + estiloTablero, baseURL: nil)
                }
            } else if !(self.propio && self.servidor?.isRunning != true) {
                self.listo = false
                self.estadoMCP = nil
                self.pintarIndicador()
                let motivo = error?.localizedDescription ?? "HTTP \(resp?.statusCode ?? 0)"
                self.mostrar(self.paginaError("El tablero no responde", "El servidor en 127.0.0.1:\(self.puerto) dejó de responder (\(motivo)). Pulsa Reintentar para volver a arrancarlo."))
            }
        }
    }

    func paginaPreparando(primeraVez: Bool) -> String {
        """
        <!doctype html><meta charset="utf-8">\(estiloPanel)
        <div class="box medio"><div class="giro"></div>
        <h1>Preparando…</h1>
        <p class="sub">\(primeraVez ? "Es la primera vez: Kanban Center crea su entorno de Python e instala lo que necesita. Tarda uno o dos minutos." : "Arrancando el servidor del tablero.")</p>
        <p class="nota" id="paso"></p></div>
        """
    }

    func paginaError(_ titulo: String, _ detalle: String) -> String {
        """
        <!doctype html><meta charset="utf-8">\(estiloPanel)
        <div class="box medio">
        <h1>\(escapar(titulo))</h1>
        <pre>\(escapar(detalle.isEmpty ? "Sin detalle." : detalle))</pre>
        <button onclick="webkit.messageHandlers.kc.postMessage('reintentar')">Reintentar</button>
        <button onclick="webkit.messageHandlers.kc.postMessage('abrirDatos')">Abrir carpeta de datos</button>
        <p class="nota">Datos y registro: <code>\(escapar(corta(datos)))</code> (servidor.log, config.json)</p>
        </div>
        """
    }

    // MARK: MCP y Claude Code

    enum EstadoClaude { case conectado, otraURL(String), no }

    func estadoClaude() -> EstadoClaude {
        let carpeta = entorno["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? casa
        let ruta = (carpeta as NSString).appendingPathComponent(".claude.json")
        guard let d = FileManager.default.contents(atPath: ruta),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = j["mcpServers"] as? [String: Any], let t = s["kanban-center"] as? [String: Any] else { return .no }
        let url = t["url"] as? String ?? ""
        return url == mcpURL ? .conectado : .otraURL(url)
    }

    func revisarMCP() {
        guard listo else { pintarIndicador(); return }
        guard let token = tokenMCP() else {
            estadoMCP = "mal:no encontré el token en el Llavero (servicio kanban-center-mcp)"
            pintarIndicador(); pintarConexiones()
            return
        }
        var r = URLRequest(url: URL(string: mcpURL)!); r.timeoutInterval = 5; r.httpMethod = "POST"
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        r.httpBody = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"kanban-center-app","version":"1.1"}}}"#.data(using: .utf8)
        pedir(r) { [weak self] d, resp, _ in
            guard let self else { return }
            let texto = d.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            self.estadoMCP = resp?.statusCode == 200 && texto.contains("kanban-center")
                ? "ok:responde con el token del Llavero" : "mal:no respondió (HTTP \(resp?.statusCode ?? 0))"
            self.pintarIndicador(); self.pintarConexiones()
        }
    }

    func pintarIndicador() {
        let (texto, color): (String, NSColor)
        if !listo {
            (texto, color) = ("● Arrancando…", .secondaryLabelColor)
        } else if estadoMCP?.hasPrefix("ok") != true {
            (texto, color) = (estadoMCP == nil ? "● Revisando MCP…" : "● MCP no responde", estadoMCP == nil ? .secondaryLabelColor : .systemRed)
        } else {
            switch estadoClaude() {
            case .conectado: (texto, color) = ("● MCP conectado a Claude", .systemGreen)
            case .otraURL: (texto, color) = ("● Claude apunta a otro puerto", .systemOrange)
            case .no: (texto, color) = ("● MCP listo · Claude sin conectar", .systemOrange)
            }
        }
        indicador.stringValue = texto
        indicador.textColor = color
    }

    @objc func abrirConexiones() {
        if panel == nil {
            let config = WKWebViewConfiguration()
            config.userContentController.add(self, name: "kc")
            let w = WKWebView(frame: .zero, configuration: config)
            w.navigationDelegate = navegacion
            w.setValue(false, forKey: "drawsBackground")
            let p = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 760),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            p.title = "Conexiones del tablero"
            p.contentView = w
            p.isReleasedWhenClosed = false
            panel = p; panelWeb = w
        }
        panel?.center()
        panel?.makeKeyAndOrderFront(nil)
        pintarConexiones()
        revisarMCP()
    }

    func estado(_ s: String?) -> String {
        guard let s else { return "<span class=\"sub\">revisando…</span>" }
        let partes = s.split(separator: ":", maxSplits: 1).map(String.init)
        return "<span class=\"\(partes[0])\">\(partes[0] == "ok" ? "✓" : "✗") \(escapar(partes.count > 1 ? partes[1] : ""))</span>"
    }

    func pintarConexiones() {
        guard let panelWeb, panel?.isVisible == true else { return }
        let servidorTexto = listo
            ? "ok:corriendo en el puerto \(puerto) (\(propio ? "lo arrancó la app y se apaga al cerrarla" : "ya estaba corriendo; la app no lo apaga"))"
            : "mal:no está listo"
        let claude: String
        switch estadoClaude() {
        case .conectado:
            claude = "<span class=\"ok\">✓ Conectado</span> como servidor MCP <code>kanban-center</code> para todas tus sesiones. El token se lee del Llavero en cada uso; no queda escrito en la configuración de Claude."
        case .otraURL(let u):
            claude = "<span class=\"aviso\">⚠ Registrado con otra URL</span> (<code>\(escapar(u))</code>). Vuelve a conectarlo para que use el puerto \(puerto)."
        case .no:
            claude = "<span class=\"mal\">✗ No conectado</span>"
        }
        let salida = salidaConectar.map { "<pre>\(escapar($0))</pre>" } ?? ""
        panelWeb.loadHTMLString("""
        <!doctype html><meta charset="utf-8">\(estiloPanel)
        <h1>Conexiones</h1>
        <p class="sub">La app arranca un servidor local (solo en este Mac) con el tablero y su MCP. Claude Code y otros clientes MCP se conectan a ese MCP para leer y mover tarjetas.</p>
        <div class="box"><h2>Servidor del tablero</h2>
        <div>Estado: \(estado(servidorTexto))</div>
        <div>MCP: <code>\(escapar(mcpURL))</code> — \(estado(listo ? estadoMCP : "mal:sin servidor"))</div>
        <div class="nota">Datos: <code>\(escapar(corta(datos)))</code> · puertos en config.json</div>
        <button onclick="webkit.messageHandlers.kc.postMessage('copiarURL')">Copiar URL del MCP</button>
        <button onclick="webkit.messageHandlers.kc.postMessage('actualizarPanel')">Volver a revisar</button></div>
        <div class="box"><h2>Claude Code</h2>
        <div>\(claude)</div>
        <button onclick="webkit.messageHandlers.kc.postMessage('conectarClaude')">\(salidaConectar == "…" ? "Conectando…" : "Conectar con Claude Code")</button>
        <p class="nota">Hace lo mismo que <code>./conectar_claude.sh</code> en la carpeta del repo. Las sesiones de Claude Code que ya estaban abiertas lo ven al reiniciarse.</p>
        \(salida)</div>
        <div class="box"><h2>Otros clientes MCP</h2>
        <ol><li>En el cliente (por ejemplo Nod: <b>Apps</b> → <b>Connect MCP</b>), agrega un servidor MCP por HTTP.</li>
        <li>Nombre: <code>Kanban Center</code></li>
        <li>URL: <code>\(escapar(mcpURL))</code></li>
        <li>Autenticación con <b>token</b> (Bearer): pega el token (botón de abajo).</li></ol>
        <button onclick="webkit.messageHandlers.kc.postMessage('copiarToken')">Copiar token</button>
        <p class="nota">El token se copia al portapapeles y se borra solo a los 90 segundos si no copiaste otra cosa.</p></div>
        """, baseURL: nil)
    }

    func conectarClaude() {
        salidaConectar = "…"
        pintarConexiones()
        correrEnFondo([recursos + "/conectar_claude.sh"], extra: ["TABLERO_DIR": datos, "TABLERO_PUERTO": String(puerto)]) { [weak self] _, salida in
            guard let self else { return }
            self.salidaConectar = salida.trimmingCharacters(in: .whitespacesAndNewlines)
            self.pintarIndicador()
            self.pintarConexiones()
        }
    }

    func copiar(_ texto: String, borrarEn segundos: Double? = nil) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(texto, forType: .string)
        guard let segundos else { return }
        let marca = pb.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + segundos) {
            if pb.changeCount == marca { pb.clearContents() }
        }
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        switch m.body as? String {
        case "reintentar": iniciar()
        case "abrirDatos": abrirDatos()
        case "copiarURL": copiar(mcpURL)
        case "actualizarPanel": pintarConexiones(); revisarMCP()
        case "conectarClaude": if salidaConectar != "…" { conectarClaude() }
        case "copiarToken":
            if let t = tokenMCP() { copiar(t, borrarEn: 90) } else { NSSound.beep() }
        default: break
        }
    }
}

let app = NSApplication.shared
let delegado = App()
app.delegate = delegado
app.setActivationPolicy(.regular)
app.run()
