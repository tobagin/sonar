/*
 * Common interface implemented by all pluggable tunnel providers.
 */

using GLib;

namespace Sonar {

    public enum TunnelAvailability {
        READY,
        NOT_READY,
        UNAVAILABLE
    }

    /**
     * Abstraction for tunnel providers (Cloudflare Quick Tunnel, ngrok, Tailscale Funnel, Local).
     */
    public interface TunnelProvider : GLib.Object {
        public abstract string get_provider_id();
        public abstract string get_display_name();
        public abstract bool requires_auth_token();
        public abstract bool is_available();
        public abstract TunnelAvailability get_availability();
        public abstract string get_diagnostic_message();
        public abstract string? get_version();

        public abstract async TunnelStatus start_async(
            int port,
            TunnelProfile? profile = null,
            Cancellable? cancellable = null
        );
        public abstract void stop();

        public abstract TunnelStatus get_status();
        public abstract string? get_public_url();
        public abstract bool is_active();

        public signal void status_changed(TunnelStatus status);
        public signal void retry_progress(int attempt, int max_attempts, int delay_ms);
        public signal void auth_action_required(string url, string message);
    }
}
