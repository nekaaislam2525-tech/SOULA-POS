package dz.soula.pos;

import android.app.Activity;
import android.os.Bundle;
import android.graphics.Bitmap;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebViewClient;
import androidx.webkit.WebViewAssetLoader;
import androidx.webkit.WebViewClientCompat;

public class MainActivity extends Activity {
    private WebView web;
    private boolean localFallbackLoaded = false;
    private WebViewAssetLoader assetLoader;

    private static final String REMOTE_APP_URL =
        "https://cdn.jsdelivr.net/gh/nekaaislam2525-tech/SOULA-POS@upgrade%2Fsoula-pos-pro/index.html";
    private static final String LOCAL_APP_URL =
        "https://appassets.androidplatform.net/assets/index.html";

    @Override public void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        assetLoader = new WebViewAssetLoader.Builder()
            .addPathHandler("/assets/", new WebViewAssetLoader.AssetsPathHandler(this))
            .build();

        web = new WebView(this);
        WebSettings settings = web.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setDatabaseEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setJavaScriptCanOpenWindowsAutomatically(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setCacheMode(WebSettings.LOAD_DEFAULT);
        web.setWebChromeClient(new WebChromeClient());
        web.setWebViewClient(new WebViewClientCompat() {
            @Override
            public WebResourceResponse shouldInterceptRequest(
                    WebView view, WebResourceRequest request) {
                return assetLoader.shouldInterceptRequest(request.getUrl());
            }

            @Override public void onPageStarted(WebView view, String url, Bitmap favicon) {
                super.onPageStarted(view, url, favicon);
            }

            @Override public void onReceivedError(
                    WebView view, int errorCode, String description, String failingUrl) {
                super.onReceivedError(view, errorCode, description, failingUrl);
                if (!localFallbackLoaded && failingUrl != null
                        && (failingUrl.startsWith("https://cdn.jsdelivr.net/gh/nekaaislam2525-tech/SOULA-POS@upgrade")
                            || failingUrl.startsWith("https://raw.githubusercontent.com/nekaaislam2525-tech/SOULA-POS/"))) {
                    localFallbackLoaded = true;
                    view.loadUrl(LOCAL_APP_URL);
                }
            }

            @Override public void onReceivedHttpError(
                    WebView view, WebResourceRequest request,
                    WebResourceResponse response) {
                super.onReceivedHttpError(view, request, response);
                if (request != null && request.isForMainFrame() && response != null
                        && response.getStatusCode() >= 400 && !localFallbackLoaded) {
                    localFallbackLoaded = true;
                    view.loadUrl(LOCAL_APP_URL);
                }
            }
        });

        setContentView(web);
        if (savedInstanceState != null) {
            if (web.restoreState(savedInstanceState) == null) {
                localFallbackLoaded = false;
                web.loadUrl(REMOTE_APP_URL);
            }
        } else {
            localFallbackLoaded = false;
            web.loadUrl(REMOTE_APP_URL);
        }
    }

    @Override protected void onSaveInstanceState(Bundle outState) {
        if (web != null) web.saveState(outState);
        super.onSaveInstanceState(outState);
    }

    @Override public void onBackPressed() {
        if (web != null && web.canGoBack()) web.goBack();
        else super.onBackPressed();
    }

    @Override protected void onDestroy() {
        if (web != null) {
            web.stopLoading();
            web.setWebChromeClient(null);
            web.setWebViewClient(new WebViewClient());
            web.destroy();
            web = null;
        }
        super.onDestroy();
    }
}
