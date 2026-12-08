import UIKit
import WebKit

final class WebEngine {
    private static let msgToken = UUID().uuidString

    private static let fsCSS = "html,body{margin:0!important;padding:0!important;width:100%!important;height:100%!important;overflow:hidden!important;background:#000!important;}#movie_player,.html5-video-player,iframe{position:fixed!important;top:0!important;left:0!important;width:100%!important;height:100%!important;max-width:none!important;max-height:none!important;z-index:999999!important;background:#000!important;}#movie_player video,.html5-video-container,.html5-main-video{position:fixed!important;top:0!important;left:0!important;width:100%!important;height:100%!important;min-width:100%!important;min-height:100%!important;max-width:none!important;max-height:none!important;transform:none!important;object-fit:cover!important;z-index:1!important;}.ytp-chrome-bottom,.ytp-chrome-top,.ytp-gradient-bottom,.ytp-gradient-top,#player-control-overlay,.player-controls-content,button{z-index:1000000!important;}ytd-masthead,#secondary,#below,#guide,#inline-preview-player,ytm-mobile-topbar-renderer,ytm-engagement-panel-section-list-renderer,ytd-enforcement-message-view-model{display:none!important;}"

    static func makeWebView(delegate: WKNavigationDelegate, isDesktop: Bool = false) -> WKWebView {
        let config = WKWebViewConfiguration()
        if let handler = delegate as? WKScriptMessageHandler {
            config.userContentController.add(handler, name: "fullscreenToggle")
        }
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = []
        config.ignoresViewportScaleLimits = false

        // e1: visibility spoof
        let e1 = "(function(){try{Object.defineProperty(document,'hidden',{get:function(){return false;}});Object.defineProperty(document,'webkitHidden',{get:function(){return false;}});Object.defineProperty(document,'visibilityState',{get:function(){return 'visible';}});Object.defineProperty(document,'webkitVisibilityState',{get:function(){return 'visible';}});document.addEventListener('visibilitychange',function(e){e.stopImmediatePropagation();},true);document.addEventListener('webkitvisibilitychange',function(e){e.stopImmediatePropagation();},true);}catch(e){}})();"

        // e2: force playsinline
        let e2 = "(function(){var origCreate=document.createElement;document.createElement=function(tag,opt){var el=origCreate.call(this,tag,opt);if(typeof tag==='string'&&tag.toLowerCase()==='video'){el.setAttribute('playsinline','');el.setAttribute('webkit-playsinline','');el.playsInline=true;}return el;};})();"

        // e3: ZOOM LOCK (NO global MutationObserver here anymore — that was the jank source)
        let e3 = "(function(){function p(e){e.preventDefault();}window.addEventListener('gesturestart',p,true);window.addEventListener('gesturechange',p,true);window.addEventListener('gestureend',p,true);document.addEventListener('gesturestart',p,true);document.addEventListener('gesturechange',p,true);document.addEventListener('gestureend',p,true);document.addEventListener('wheel',function(e){if(e.ctrlKey||e.metaKey){e.preventDefault();}},{passive:false,capture:true});document.addEventListener('keydown',function(e){if((e.ctrlKey||e.metaKey)&&(e.key==='+'||e.key==='-'||e.key==='='||e.key==='0')){e.preventDefault();}},true);window.__fixMeta=function(){var m=document.querySelectorAll('meta[name=viewport]');m.forEach(function(v){var c=v.getAttribute('content')||'';if(/user-scalable/i.test(c)){c=c.replace(/user-scalable\\s*=\\s*[a-z]+/i,'user-scalable=no');}else{c+=(c?',':'')+'user-scalable=no';}if(/maximum-scale/i.test(c)){c=c.replace(/maximum-scale\\s*=\\s*[0-9.]+/i,'maximum-scale=1');}else{c+=(c?',':'')+'maximum-scale=1';}if(/minimum-scale/i.test(c)){c=c.replace(/minimum-scale\\s*=\\s*[0-9.]+/i,'minimum-scale=1');}else{c+=(c?',':'')+'minimum-scale=1';}v.setAttribute('content',c);});};window.__fixMeta();})();"

        // eModal: rip out the ad-blocker popup + re-run viewport fix — but DEBOUNCED to one run per 250ms
        // (previously two separate observers fired querySelectorAll on EVERY mutation, thrashing the
        //  main thread so WebKit stopped compositing the <video> layer => black video + audio playing)
        let eModal = "(function(){var sel='ytd-enforcement-message-view-model,ytd-enforcement-message,yt-enforcement-message-view-model,.ytd-enforcement-message';function kill(){try{document.querySelectorAll(sel).forEach(function(n){var d=(n.closest&&n.closest('tp-yt-paper-dialog,ytd-dialog,paper-dialog'))||n;d.remove();});document.querySelectorAll('tp-yt-paper-dialog,ytd-dialog').forEach(function(d){var t=(d.textContent||'');if(/ad blocker|adblock|allow youtube ads|video player will be blocked|not allowed on youtube/i.test(t)){d.remove();}});}catch(e){}}var pending=false;function onMut(){if(pending)return;pending=true;setTimeout(function(){pending=false;try{if(window.__fixMeta)window.__fixMeta();}catch(e){}kill();},250);}try{new MutationObserver(onMut).observe(document.documentElement,{childList:true,subtree:true});}catch(e){}document.addEventListener('DOMContentLoaded',function(){kill();});})();"

        config.userContentController.addUserScript(
            WKUserScript(source: e1 + e2 + e3 + eModal, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )

        let blockRules = """
        [
            {
                "trigger": { "url-filter": ".*youtube.com.*" },
                "action": {
                    "type": "css-display-none",
                    "selector": "ytd-ad-slot-renderer, ytd-promoted-sparkles-web-renderer, ytd-banner-promo-renderer, #masthead-ad, .ytp-ad-overlay-container, .ytp-ad-image-overlay"
                }
            }
        ]
        """
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "PeekabooAdBlocker",
            encodedContentRuleList: blockRules
        ) { ruleList, _ in
            if let ruleList = ruleList {
                DispatchQueue.main.async {
                    config.userContentController.add(ruleList)
                }
            }
        }

        let s1 = "HTMLVideoElement.prototype.webkitEnterFullscreen=function(){};"
        let s2 = "HTMLVideoElement.prototype.webkitEnter
