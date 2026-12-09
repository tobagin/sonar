/*
 * Background GNotification dispatcher with method and path filtering.
 */

using GLib;

namespace Sonar {

    /**
     * Dispatches desktop notifications via GLib.Application when incoming webhooks match filters.
     */
    public class NotificationManager : GLib.Object {
        public delegate bool FocusCheckFunc();

        private unowned GLib.Application? app;
        private GLib.Settings? settings;
        private FocusCheckFunc? is_focused_fn;

        public NotificationManager(
            GLib.Application? app,
            WebhookServer server,
            GLib.Settings? settings,
            owned FocusCheckFunc? is_focused_fn = null
        ) {
            this.app = app;
            this.settings = settings;
            this.is_focused_fn = (owned) is_focused_fn;

            server.request_received.connect(this._on_request_received);
        }

        public static bool should_notify(
            WebhookRequest request,
            bool enabled,
            string path_filter,
            string method_filter
        ) {
            if (!enabled) return false;

            string mf = method_filter.strip().up();
            if (mf.length > 0 && mf != "ALL" && request.method.up() != mf) {
                return false;
            }

            string pf = path_filter.strip();
            if (pf.length > 0 && pf != "*" && !PatternSpec.match_simple(pf, request.path)) {
                return false;
            }
            return true;
        }

        private void _on_request_received(WebhookRequest request) {
            if (this.app == null || this.settings == null) return;
            if (this.is_focused_fn != null && this.is_focused_fn()) return;

            bool enabled = this.settings.get_boolean("notifications-enabled");
            string path_filter = this.settings.get_string("notifications-path-filter");
            string method_filter = this.settings.get_string("notifications-method-filter");

            if (!should_notify(request, enabled, path_filter, method_filter)) return;

            string title = @"$(request.method) $(request.path)";
            string prov = request.provider != null ? @"$(request.provider) · " : "";
            string body = @"$prov$(request.body.length) B received";

            var notif = new Notification(title);
            notif.set_body(body);
            notif.set_icon(new ThemedIcon("network-receive-symbolic"));
            this.app.send_notification(@"sonar-req-$(request.id)", notif);
        }
    }
}
