import SwiftUI
import WebKit
import CoreImage.CIFilterBuiltins

/// 扫码登录：在隔离 WKWebView 里加载汽水官方安全 SDK 完成取码/确认，
/// 二维码交回原生用 CoreImage 渲染（用汽水 App 扫）。不索要账号密码。
struct LoginView: View {
    @Environment(\.dismiss) private var dismiss
    var onSuccess: () -> Void
    @State private var status = "正在连接汽水官方登录组件…"
    @State private var qrImage: UIImage?
    @State private var reloadToken = UUID()

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let qrImage {
                    Image(uiImage: qrImage).interpolation(.none).resizable()
                        .frame(width: 260, height: 260)
                        .padding(12).background(.white).clipShape(RoundedRectangle(cornerRadius: 16))
                } else {
                    ProgressView().controlSize(.large).padding(.top, 80)
                }
                Text(status).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Text("打开汽水音乐 App 扫码确认。登录会话只保存在本机。")
                    .font(.footnote).foregroundStyle(.tertiary)
                Button("重新取码") { qrImage = nil; status = "正在重新取码…"; reloadToken = UUID() }
                Spacer()
            }
            .padding()
            .navigationTitle("登录汽水音乐")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .background(LoginWebView(reloadToken: reloadToken) { message in
                switch message {
                case .qr(let url):
                    qrImage = Self.makeQR(url); status = "请用汽水音乐 App 扫码并确认"
                case .scanned: status = "已扫码，请在汽水音乐里确认"
                case .confirmed(let cookies):
                    SodaAPI.shared.cookies = cookies
                    status = "登录成功"; onSuccess(); dismiss()
                case .error(let text): status = text
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).opacity(1).allowsHitTesting(false))
        }
    }

    static func makeQR(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

enum LoginMessage {
    case qr(String), scanned, confirmed([String: String]), error(String)
}

struct LoginWebView: UIViewRepresentable {
    var reloadToken: UUID
    var onMessage: (LoginMessage) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onMessage: onMessage) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "sodaLogin")
        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
        context.coordinator.webView = web
        Task { await context.coordinator.start() }
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {
        if context.coordinator.token != reloadToken {
            context.coordinator.token = reloadToken
            Task { await context.coordinator.start() }
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var onMessage: (LoginMessage) -> Void
        weak var webView: WKWebView?
        var token: UUID?
        init(onMessage: @escaping (LoginMessage) -> Void) { self.onMessage = onMessage }

        @MainActor func start() async {
            do {
                try await SodaAPI.shared.registerDeviceIfNeeded()
                let html = Self.pageHTML(deviceID: SodaAPI.shared.deviceID,
                                         installID: SodaAPI.shared.installID)
                webView?.loadHTMLString(html, baseURL: URL(string: "https://api.qishui.com"))
            } catch {
                onMessage(.error((error as? LocalizedError)?.errorDescription ?? "设备初始化失败"))
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "qr": if let url = body["url"] as? String { onMessage(.qr(url)) }
            case "scanned": onMessage(.scanned)
            case "error": onMessage(.error(body["message"] as? String ?? "登录失败"))
            case "confirmed":
                Task { @MainActor in
                    let cookies = await webView?.configuration.websiteDataStore.httpCookieStore.allCookies() ?? []
                    var jar: [String: String] = [:]
                    for cookie in cookies where cookie.domain.hasSuffix("qishui.com") {
                        jar[cookie.name] = cookie.value
                    }
                    if jar["sessionid"] != nil || jar["sessionid_ss"] != nil {
                        onMessage(.confirmed(jar))
                    } else {
                        onMessage(.error("已确认但没拿到登录会话，请重试"))
                    }
                }
            default: break
            }
        }

        static func pageHTML(deviceID: String, installID: String) -> String {
            """
            <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><script>
            const post = (type, extra) => window.webkit.messageHandlers.sodaLogin.postMessage({type, ...extra});
            const delay = ms => new Promise(r => setTimeout(r, ms));
            const cookie = n => document.cookie.split(';').map(s=>s.trim()).find(s=>s.startsWith(n+'='))?.slice(n.length+1) || '';
            const trace = [...crypto.getRandomValues(new Uint8Array(4))].map(v=>v.toString(16).padStart(2,'0')).join('');
            const portrait = crypto.randomUUID() + '.login';
            document.cookie = 'biz_trace_id=' + trace + ';path=/;Secure;SameSite=Lax';
            let sourceInfo = '';
            async function request(path, fields, body, json) {
              const url = new URL(path, 'https://api.qishui.com');
              if (fields) for (const [k,v] of Object.entries(fields)) url.searchParams.set(k,v);
              const headers = {Accept:'application/json, text/javascript'};
              if (path.startsWith('/passport/')) {
                url.searchParams.set('p_zt', window.$SECURE_VERSION || '0');
                url.searchParams.set('p_bd', window._sdkGlueVersionMap?.bdmsVersion || '0');
                url.searchParams.set('request_host', encodeURIComponent(location.origin));
                url.searchParams.set('account_sdk_source_info', sourceInfo);
                headers['x-tt-passport-csrf-token'] = cookie('passport_csrf_token') || cookie('passport_csrf_token_default');
                headers['x-tt-passport-verify-portrait'] = portrait;
                headers['x-tt-passport-trace-id'] = trace;
              }
              if (body != null) headers['Content-Type'] = json ? 'application/json' : 'application/x-www-form-urlencoded';
              const resp = await fetch(url.href, {method: body==null?'GET':'POST', credentials:'include', headers, body});
              if (!resp.ok) throw new Error('汽水登录接口不可用 HTTP ' + resp.status);
              return resp.json();
            }
            function checked(v, stage) {
              const code = [v?.data?.error_code, v?.error_code, v?.status_code].map(Number).find(x=>Number.isFinite(x)&&x!==0);
              if (code === 2046) throw new Error('汽水要求官方安全验证（2046），请先在官方 App 完成验证后重新取码');
              if (code || v?.message !== 'success') throw new Error('汽水'+stage+'失败（错误码 '+(code||'未提供')+'）');
              return v.data;
            }
            async function loadSDK() {
              await new Promise((resolve, reject) => {
                const s = document.createElement('script');
                s.src = 'https://lf-headquarters-speed.yhgfb-cn-static.com/obj/rc-client-security/web/glue/1.0.0.36/sdk-glue.js';
                s.onload = resolve; s.onerror = () => reject(new Error('汽水官方登录组件加载失败'));
                document.head.appendChild(s);
              });
              window._SdkGlueInit({self:{aid:386088,pageId:24554}, bdms:{aid:386088,paths:['/passport']}});
              const deadline = Date.now() + 20000;
              while (typeof window.bdms?.init !== 'function' || window._SdkGlueLoadingMap?.bdms) {
                if (Date.now() > deadline) throw new Error('汽水登录组件初始化超时');
                await delay(100);
              }
              const info = {hardwareConcurrency:navigator.hardwareConcurrency, webdriver:navigator.webdriver===true, plugins:navigator.plugins?.length, notificationPermission:window.Notification?.permission || 'none',
                innerHeight, innerWidth, outerHeight, outerWidth,
                request_host:location.host, request_pathname:location.pathname,
                browser:{t:String(Date.now()).split('').reverse().join('')}};
              sourceInfo = [...new TextEncoder().encode(JSON.stringify(info))].map(v=>(v^5).toString(16)).join('');
              const options = {aid:386088, service:'api.qishui.com', host:'https://api.qishui.com', unionHost:'', union:false, needFid:false, fid:'', migrate_priority:0};
              const state = await request('/ttwid/check/', null, JSON.stringify(options), true);
              if (Number(state.status_code) > 1001) {
                const reg = await request('/ttwid/register/', null, JSON.stringify({...options, migrate_info:state.migrate_info}), true);
                if (Number(reg.status_code) !== 0) throw new Error('汽水浏览器会话注册失败');
              }
            }
            (async () => {
              try {
                await loadSDK();
                const common = {aid:'386088', passport_jssdk_version:'2.4.13', passport_jssdk_type:'normal',
                  is_from_ttaccountsdk:'1', account_sdk_source:'web', language:'zh', is_new_login:'1',
                  is_from_iesaccountsaas:'1', device_platform:'PC', version_code:'3.7.0',
                  device_id:'\(deviceID)', did:'\(deviceID)', install_id:'\(installID)', iid:'\(installID)',
                  biz_trace_id:trace, p_js_v:'2.4.13', p_js_t:'pro', p_ver:'1.0.29'};
                const extra = {next:'https://api.qishui.com', need_logo:'false', need_short_url:'false', is_new_login:'1'};
                const data = checked(await request('/passport/web/get_qrcode/', {...common, ...extra}), '取码');
                const token = new URL(data.qrcode_index_url).searchParams.get('token');
                if (!token || typeof data.token !== 'string') throw new Error('汽水返回的二维码无效');
                const scan = 'https://bff-pc.qishui.com/light/invoke/scan_login?token=' +
                  encodeURIComponent(token) + '&os=Windows&computer_name=' + encodeURIComponent('SodaMusic iOS');
                post('qr', {url: scan});
                const body = String(new URLSearchParams({...extra, is_frontier:'true', token:data.token}));
                const deadline = Date.now() + 210000;
                let failures = 0;
                while (Date.now() < deadline) {
                  await delay(2000);
                  while (document.hidden && Date.now() < deadline) await delay(500);
                  let result;
                  try { result = checked(await request('/passport/web/check_qrconnect/', common, body), '扫码确认'); failures = 0; }
                  catch (e) {
                    if (/2156|TypeError|AbortError|Failed to fetch/.test(e.message) && ++failures <= 5) continue;
                    throw e;
                  }
                  const state = String(result?.status);
                  if (state === 'confirmed' || state === '3') { post('confirmed'); return; }
                  if (state === 'scanned' || state === '2') post('scanned');
                  else if (state !== 'new' && state !== '1') throw new Error('二维码已失效，请重新取码');
                }
                throw new Error('二维码已过期，请重新取码');
              } catch (e) { post('error', {message: e.message || '登录失败'}); }
            })();
            </script></body></html>
            """
        }
    }
}
