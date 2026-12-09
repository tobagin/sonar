/*
 * Manager for webhook signature verification profiles and keyring-backed secrets.
 */

using GLib;
using Json;
using Gee;

namespace Sonar {

    /**
     * Manages SignatureProfile definitions and evaluates incoming webhook signatures.
     */
    public class SignatureProfileManager : GLib.Object {
        private Gee.ArrayList<SignatureProfile> profiles;
        private HashTable<string, string> secret_cache;
        private File data_dir;
        private File config_file;
        private SecurityManager security_manager;

        public signal void profiles_changed();

        public SignatureProfileManager(owned string? data_dir_path = null) {
            this.profiles = new Gee.ArrayList<SignatureProfile>();
            this.secret_cache = new HashTable<string, string>(str_hash, str_equal);
            this.security_manager = SecurityManager.get_default();

            if (data_dir_path == null) {
                var xdg_data_home = Environment.get_variable("XDG_DATA_HOME");
                if (xdg_data_home != null && xdg_data_home.length > 0) {
                    data_dir_path = GLib.Path.build_filename(xdg_data_home, "sonar");
                } else {
                    data_dir_path = GLib.Path.build_filename(Environment.get_user_data_dir(), "sonar");
                }
            }

            this.data_dir = File.new_for_path(data_dir_path);
            try {
                if (!this.data_dir.query_exists()) {
                    this.data_dir.make_directory_with_parents();
                }
            } catch (Error e) {
                if (e.code != IOError.EXISTS) {
                    warning("Failed to create signature profiles directory: %s", e.message);
                }
            }

            this.config_file = this.data_dir.get_child("signature_profiles.json");
            this.load_profiles();
        }

        public Gee.List<SignatureProfile> get_profiles() {
            return this.profiles.read_only_view;
        }

        public void add_profile(SignatureProfile profile) {
            this.profiles.add(profile);
            this.save_profiles();
            this.profiles_changed();
        }

        public void update_profile(SignatureProfile updated) {
            for (int i = 0; i < this.profiles.size; i++) {
                if (this.profiles[i].id == updated.id) {
                    this.profiles[i] = updated;
                    break;
                }
            }
            this.save_profiles();
            this.profiles_changed();
        }

        public async void set_profile_secret_async(SignatureProfile profile, string secret) {
            if (secret.length == 0) {
                this.secret_cache.remove(profile.id);
                return;
            }
            this.secret_cache.set(profile.id, secret);
            try {
                yield this.security_manager.store_credential(
                    "webhook-secret-" + profile.id,
                    secret,
                    @"Sonar Webhook Secret ($(profile.name))"
                );
            } catch (GLib.Error e) {
                warning("Failed to store webhook secret in keyring: %s", e.message);
            }
        }

        public void set_secret_in_memory(string profile_id, string secret) {
            if (secret.length == 0) {
                this.secret_cache.remove(profile_id);
            } else {
                this.secret_cache.set(profile_id, secret);
            }
        }

        public string? get_cached_secret(string profile_id) {
            return this.secret_cache.lookup(profile_id);
        }

        public async void load_secrets_async() {
            foreach (var profile in this.profiles) {
                try {
                    string? secret = yield this.security_manager.retrieve_credential(
                        "webhook-secret-" + profile.id
                    );
                    if (secret != null && secret.length > 0) {
                        this.secret_cache.set(profile.id, secret);
                    }
                } catch (GLib.Error e) {
                    warning("Failed to load secret for profile %s: %s", profile.name, e.message);
                }
            }
        }

        public async void delete_profile_async(string profile_id) {
            for (int i = 0; i < this.profiles.size; i++) {
                if (this.profiles[i].id == profile_id) {
                    this.profiles.remove_at(i);
                    break;
                }
            }
            this.secret_cache.remove(profile_id);
            this.save_profiles();
            try {
                yield this.security_manager.delete_credential("webhook-secret-" + profile_id);
            } catch (GLib.Error e) {
                warning("Failed to delete secret for profile %s: %s", profile_id, e.message);
            }
            this.profiles_changed();
        }

        public void verify_request(WebhookRequest request) {
            request.signature_status = "none";
            request.signature_profile_name = null;

            foreach (var profile in this.profiles) {
                if (!profile.enabled) {
                    continue;
                }
                if (!this._matches_path(profile.path_pattern, request.path)) {
                    continue;
                }

                string? sig_value = this._lookup_header_case_insensitive(request.headers, profile.header_name);
                if (sig_value == null || sig_value.length == 0) {
                    continue;
                }

                string? secret = this.secret_cache.lookup(profile.id);
                if (secret == null || secret.length == 0) {
                    continue;
                }

                bool valid = evaluate_profile(profile, request.body, sig_value, secret);
                request.signature_profile_name = profile.name;
                request.signature_status = valid ? "valid" : "invalid";
                if (valid) {
                    return;
                }
            }
        }

        public static bool evaluate_profile(SignatureProfile profile, string body, string signature, string secret) {
            string? prefix = profile.prefix.length > 0 ? profile.prefix : null;
            switch (profile.provider.down()) {
                case "github":
                    return SignatureValidator.validate_github_signature(body, signature, secret);
                case "stripe":
                    return SignatureValidator.validate_stripe_signature(body, signature, secret);
                case "hmac-sha1":
                    return SignatureValidator.validate_hmac_sha1(body, signature, secret, prefix);
                case "hmac-sha512":
                    return SignatureValidator.validate_hmac(
                        body, signature, secret, SignatureValidator.Algorithm.HMAC_SHA512, prefix
                    );
                case "hmac-sha256":
                default:
                    return SignatureValidator.validate_hmac_sha256(body, signature, secret, prefix);
            }
        }

        private bool _matches_path(string pattern, string path) {
            if (pattern.length == 0 || pattern == "*") {
                return true;
            }
            return PatternSpec.match_simple(pattern, path);
        }

        private string? _lookup_header_case_insensitive(HashTable<string, string> headers, string target_name) {
            string target_lower = target_name.down();
            string? found = null;
            headers.foreach((key, val) => {
                if (found == null && key.down() == target_lower) {
                    found = val;
                }
            });
            return found;
        }

        public void save_profiles() {
            try {
                var builder = new Json.Builder();
                builder.begin_array();
                foreach (var profile in this.profiles) {
                    builder.add_value(profile.to_json());
                }
                builder.end_array();

                var gen = new Json.Generator();
                gen.set_root(builder.get_root());
                gen.pretty = true;
                gen.indent = 2;

                var data = gen.to_data(null);
                var tmp = this.data_dir.get_child("signature_profiles.json.tmp");
                tmp.replace_contents(data.data, null, false, FileCreateFlags.REPLACE_DESTINATION, null);
                tmp.move(this.config_file, FileCopyFlags.OVERWRITE);
            } catch (Error e) {
                warning("Failed to save signature profiles: %s", e.message);
            }
        }

        public void load_profiles() {
            if (!this.config_file.query_exists()) {
                return;
            }
            try {
                uint8[] contents;
                this.config_file.load_contents(null, out contents, null);
                var parser = new Json.Parser();
                parser.load_from_data((string) contents);
                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.ARRAY) {
                    return;
                }
                this.profiles.clear();
                root.get_array().foreach_element((arr, idx, node) => {
                    var profile = SignatureProfile.from_json(node);
                    if (profile != null) {
                        this.profiles.add(profile);
                    }
                });
            } catch (Error e) {
                warning("Failed to load signature profiles: %s", e.message);
            }
        }
    }
}
