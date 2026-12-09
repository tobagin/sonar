/*
 * Pluggable tunnel coordinator managing Cloudflared, ngrok, Tailscale Funnel, and Local providers.
 */

using GLib;
using Json;
using Gee;

namespace Sonar {

    /**
     * Coordinates tunnel providers, saved profiles, and clean stop-before-switch lifecycle.
     */
    public class TunnelManager : GLib.Object {
        private Gee.HashMap<string, TunnelProvider> providers;
        private Gee.ArrayList<string> provider_order;
        private Gee.ArrayList<TunnelProfile> profiles;
        private string active_provider_id = "cloudflared";
        private string active_profile_id = "";
        private string ngrok_domain = "";
        private string ngrok_region = "";
        private string tailscale_hostname = "sonar";

        private GLib.Settings? settings = null;
        private File data_dir;
        private File profiles_file;

        public signal void status_changed(TunnelStatus status);
        public signal void retry_progress(int attempt, int max_attempts, int delay_ms);
        public signal void auth_action_required(string url, string message);
        public signal void provider_changed(string provider_id);
        public signal void profiles_changed();

        public TunnelManager(owned string? data_dir_path = null, bool auto_load_credentials = true) {
            this.providers = new Gee.HashMap<string, TunnelProvider>();
            this.provider_order = new Gee.ArrayList<string>();
            this.profiles = new Gee.ArrayList<TunnelProfile>();
            bool isolated_data_dir = (data_dir_path != null && data_dir_path.length > 0);

            if (!isolated_data_dir) {
                var xdg = Environment.get_variable("XDG_DATA_HOME");
                data_dir_path = (xdg != null && xdg.length > 0)
                    ? GLib.Path.build_filename(xdg, "sonar")
                    : GLib.Path.build_filename(Environment.get_user_data_dir(), "sonar");
            }
            this.data_dir = File.new_for_path(data_dir_path);
            try {
                if (!this.data_dir.query_exists()) {
                    this.data_dir.make_directory_with_parents();
                }
            } catch (Error e) {
                if (e.code != IOError.EXISTS) {
                    warning("Failed to create tunnel data directory: %s", e.message);
                }
            }
            this.profiles_file = this.data_dir.get_child("tunnel_profiles.json");

            this._register_provider(new CloudflaredProvider());
            this._register_provider(new NgrokProvider(auto_load_credentials));
            this._register_provider(new TailscaleProvider(this.data_dir.get_path(), isolated_data_dir));
            this._register_provider(new LocalProvider());

            this._load_settings();
            this._load_profiles();
        }

        private void _register_provider(TunnelProvider provider) {
            string id = provider.get_provider_id();
            this.providers.set(id, provider);
            this.provider_order.add(id);

            provider.status_changed.connect((st) => {
                if (id == this.active_provider_id) {
                    this.status_changed(st);
                }
            });
            provider.retry_progress.connect((attempt, max_attempts, delay_ms) => {
                if (id == this.active_provider_id) {
                    this.retry_progress(attempt, max_attempts, delay_ms);
                }
            });
            provider.auth_action_required.connect((url, msg) => {
                this.auth_action_required(url, msg);
            });
        }

        private void _load_settings() {
            var schema_source = SettingsSchemaSource.get_default();
            if (schema_source != null && schema_source.lookup(Config.APP_ID, true) != null) {
                this.settings = new GLib.Settings(Config.APP_ID);
                string saved_provider = this.settings.get_string("tunnel-provider");
                if (this.providers.has_key(saved_provider)) {
                    this.active_provider_id = saved_provider;
                }
                this.active_profile_id = this.settings.get_string("tunnel-active-profile");
                this.ngrok_domain = this.settings.get_string("ngrok-domain");
                this.ngrok_region = this.settings.get_string("ngrok-region");
                if (this.settings.settings_schema.has_key("tailscale-hostname")) {
                    this.set_tailscale_hostname(this.settings.get_string("tailscale-hostname"), false);
                }
            }
        }

        public string get_active_provider_id() {
            return this.active_provider_id;
        }

        public TunnelProvider get_active_provider() {
            var prov = this.providers.get(this.active_provider_id);
            if (prov == null) {
                prov = this.providers.get("cloudflared");
            }
            return prov;
        }

        public TunnelProvider? get_provider(string provider_id) {
            return this.providers.get(provider_id);
        }

        public Gee.List<TunnelProvider> get_all_providers() {
            var list = new Gee.ArrayList<TunnelProvider>();
            foreach (var id in this.provider_order) {
                var p = this.providers.get(id);
                if (p != null) {
                    list.add(p);
                }
            }
            return list.read_only_view;
        }

        public void set_active_provider(string provider_id) {
            if (!this.providers.has_key(provider_id) || provider_id == this.active_provider_id) {
                return;
            }

            var current = this.get_active_provider();
            if (current.is_active()) {
                current.stop();
            }

            this.active_provider_id = provider_id;
            if (this.settings != null) {
                this.settings.set_string("tunnel-provider", provider_id);
            }

            this.provider_changed(provider_id);
            this.status_changed(this.get_status());
        }

        public string get_ngrok_domain() {
            return this.ngrok_domain;
        }

        public string get_ngrok_region() {
            return this.ngrok_region;
        }

        public void set_ngrok_options(string domain, string region) {
            this.ngrok_domain = domain.strip();
            this.ngrok_region = region.strip();
            if (this.settings != null) {
                this.settings.set_string("ngrok-domain", this.ngrok_domain);
                this.settings.set_string("ngrok-region", this.ngrok_region);
            }
        }

        public string get_tailscale_hostname() {
            return this.tailscale_hostname;
        }

        public void set_tailscale_hostname(string hostname, bool persist = true) {
            string cleaned = hostname.strip();
            this.tailscale_hostname = cleaned.length > 0 ? cleaned : "sonar";
            var ts = this.providers.get("tailscale") as TailscaleProvider;
            if (ts != null) {
                ts.set_hostname(this.tailscale_hostname);
            }
            if (persist && this.settings != null && this.settings.settings_schema.has_key("tailscale-hostname")) {
                this.settings.set_string("tailscale-hostname", this.tailscale_hostname);
            }
        }

        public Gee.List<TunnelProfile> get_profiles() {
            return this.profiles.read_only_view;
        }

        public string get_active_profile_id() {
            return this.active_profile_id;
        }

        public TunnelProfile? get_active_profile() {
            foreach (var p in this.profiles) {
                if (p.id == this.active_profile_id) {
                    return p;
                }
            }
            return null;
        }

        public void set_active_profile_id(string profile_id) {
            this.active_profile_id = profile_id;
            if (this.settings != null) {
                this.settings.set_string("tunnel-active-profile", profile_id);
            }
            var selected = this.get_active_profile();
            if (selected != null) {
                if (selected.provider == "ngrok") {
                    this.set_ngrok_options(selected.ngrok_domain, selected.ngrok_region);
                }
                if (this.providers.has_key(selected.provider)) {
                    this.set_active_provider(selected.provider);
                }
            }
        }

        public void add_profile(TunnelProfile profile) {
            this.profiles.add(profile);
            this._save_profiles();
            this.profiles_changed();
        }

        public bool remove_profile(string profile_id) {
            for (int i = 0; i < this.profiles.size; i++) {
                if (this.profiles.get(i).id == profile_id) {
                    this.profiles.remove_at(i);
                    if (this.active_profile_id == profile_id) {
                        this.active_profile_id = "";
                        if (this.settings != null) {
                            this.settings.set_string("tunnel-active-profile", "");
                        }
                    }
                    this._save_profiles();
                    this.profiles_changed();
                    return true;
                }
            }
            return false;
        }

        private TunnelProfile? _resolve_effective_profile() {
            var profile = this.get_active_profile();
            if (profile != null && profile.provider == this.active_provider_id) {
                return profile;
            }
            if (this.active_provider_id == "ngrok" &&
                (this.ngrok_domain.length > 0 || this.ngrok_region.length > 0)) {
                return new TunnelProfile.with_details("Active", "ngrok", this.ngrok_domain, this.ngrok_region);
            }
            return null;
        }

        public async TunnelStatus start_async(int port = 8000, string protocol = "http", Cancellable? cancellable = null) {
            var provider = this.get_active_provider();
            return yield provider.start_async(port, this._resolve_effective_profile(), cancellable);
        }

        public void stop() {
            this.get_active_provider().stop();
        }

        public TunnelStatus get_status() {
            return this.get_active_provider().get_status();
        }

        public string? get_public_url() {
            return this.get_active_provider().get_public_url();
        }

        public bool is_active() {
            return this.get_active_provider().is_active();
        }

        public bool set_auth_token(string token) {
            var ngrok = this.providers.get("ngrok") as NgrokProvider;
            return ngrok != null ? ngrok.set_auth_token(token) : false;
        }

        public void refresh_auth_token() {
            var ngrok = this.providers.get("ngrok") as NgrokProvider;
            if (ngrok != null) {
                ngrok.refresh_auth_token();
            }
        }

        public void kill_all() {
            foreach (var prov in this.providers.values) {
                if (prov.is_active()) {
                    prov.stop();
                }
            }
            var ngrok = this.providers.get("ngrok") as NgrokProvider;
            if (ngrok != null) {
                ngrok.kill_all();
            }
            var ts = this.providers.get("tailscale") as TailscaleProvider;
            if (ts != null) {
                ts.shutdown_daemon();
            }
        }

        public static string? get_version() {
            return NgrokProvider.get_ngrok_version();
        }

        private void _load_profiles() {
            if (!this.profiles_file.query_exists()) {
                return;
            }
            try {
                uint8[] contents;
                this.profiles_file.load_contents(null, out contents, null);
                var parser = new Json.Parser();
                parser.load_from_data((string) contents);
                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.ARRAY) {
                    return;
                }
                root.get_array().foreach_element((arr, idx, elem) => {
                    var p = TunnelProfile.from_json(elem);
                    if (p != null) {
                        this.profiles.add(p);
                    }
                });
            } catch (Error e) {
                warning("Failed to load tunnel profiles: %s", e.message);
            }
        }

        private void _save_profiles() {
            try {
                var builder = new Json.Builder();
                builder.begin_array();
                foreach (var p in this.profiles) {
                    builder.add_value(p.to_json());
                }
                builder.end_array();

                var gen = new Json.Generator();
                gen.set_root(builder.get_root());
                gen.pretty = true;
                gen.indent = 2;

                var tmp = this.data_dir.get_child("tunnel_profiles.json.tmp");
                tmp.replace_contents(gen.to_data(null).data, null, false,
                                     FileCreateFlags.REPLACE_DESTINATION, null);
                tmp.move(this.profiles_file, FileCopyFlags.OVERWRITE);
            } catch (Error e) {
                warning("Failed to save tunnel profiles: %s", e.message);
            }
        }

        ~TunnelManager() {
            foreach (var prov in this.providers.values) {
                if (prov.is_active()) {
                    prov.stop();
                }
            }
        }
    }
}
