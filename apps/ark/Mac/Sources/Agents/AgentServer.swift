import Foundation
import VxAgents

typealias AgentServer = LocalAgentServer

enum AgentDemoAssets {
    /// /demo → supper.html; /demo/supper.css, /demo/supper.js, /demo/img/supper-*.jpg → those files.
    static func file(_ path: String) -> AgentResponse {
        let name = path == "/demo" || path == "/demo/" ? "supper.html" : (path as NSString).lastPathComponent
        let types = ["html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8",
                     "js": "text/javascript; charset=utf-8", "jpg": "image/jpeg"]
        let ext = (name as NSString).pathExtension
        guard name.hasPrefix("supper"), let type = types[ext],
              let url = Bundle.main.url(forResource: (name as NSString).deletingPathExtension, withExtension: ext),
              let data = try? Data(contentsOf: url) else { return AgentResponse(status: 404, body: "Not found") }
        var response = AgentResponse(status: 200, contentType: type, data: data)
        // Always the copy in this build, never one a restored tab cached.
        response.headers["Cache-Control"] = ext == "jpg" ? "max-age=86400" : "no-store"
        return response
    }

}
