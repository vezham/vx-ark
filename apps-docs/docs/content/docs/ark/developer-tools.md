---
title: Developer tools catalog
description: Create and configure Ark’s developer tools feed for a beta release.
---

Ark reads its catalog address from `developerToolsFeedUrl` in `apps/ark/vx.deploy.yaml`. The value ships in both apps. The placeholder `https://ark-tools.invalid/catalog.json` displays an unpublished message in Settings and makes no request.

## Try the bundled page audit

Open a webpage, then choose **Audit current webpage** in developer tools settings. The snapshot reports the document title, language, meta description, missing image alt attributes and navigation load time when WebKit supplies it. The report runs locally in an isolated content world and works while the feed is unpublished.

## Publish the first catalog

1. Create a static UTF-8 JSON file named `catalog.json` on a Vezham-controlled HTTPS host. For an empty catalog, publish `{"devtools":[]}`. Serve it with HTTP 200 and the content type `application/json`.
2. To list a tool, give it a stable unique ID, a name, a short summary and a display version. Use real entries when the tool is available. The example below illustrates the format.
3. Replace the placeholder in `apps/ark/vx.deploy.yaml` with the final HTTPS URL and rebuild both apps. Later catalog edits at that URL appear when a user checks for tools.
4. On Mac, open Settings → Advanced. On iPhone or iPad, open Settings. Choose **Check developer tools catalog**. An empty catalog displays **No tools have been published yet.**

```json
{
  "devtools": [
    {
      "id": "page-audit",
      "name": "Page Audit",
      "summary": "Inspect page accessibility and performance.",
      "display": "1.0.0"
    }
  ]
}
```

## Distribution status

Ark 1.0.4 displays catalog metadata on demand. Installing or executing a native plugin requires a separate Mac loader, Vezham signing identity, authenticated package manifest and compatible plugin API. Publishing the example entry alone does not install a tool. Search’s native plugins depend on AppKit. An iOS tool needs an implementation bundled with the mobile app.

Ark’s Sparkle app-update feed remains configured under `targets.macos.release.sparkle`. The CloudKit sync container is a separate Apple Developer capability and is still pending provisioning.
