/*
 * Persistent storage manager for webhook requests and templates.
 */

using Json;
using GLib;

namespace Sonar {

    /**
     * Storage for webhook requests with persistent history and templates support.
     */
    public class RequestStorage : GLib.Object {
        private Gee.ArrayList<WebhookRequest> _requests;
        private Gee.ArrayList<WebhookRequest> _history;
        private Gee.ArrayList<RequestTemplate> _templates;
        private RequestIndex _index;
        private int _max_requests;
        private int _max_history;
        private int _retention_days = 0;
        private File _data_dir;
        private File _history_file;
        private File _templates_file;

        public signal void request_added(WebhookRequest request);
        public signal void requests_cleared();
        public signal void history_changed();
        public signal void template_added(RequestTemplate template);
        public signal void template_updated(RequestTemplate template);
        public signal void template_deleted(string template_id);
        public signal void templates_changed();

        public RequestStorage(int max_history = 1000, owned string? data_dir = null) {
            this._requests = new Gee.ArrayList<WebhookRequest>();
            this._history = new Gee.ArrayList<WebhookRequest>();
            this._templates = new Gee.ArrayList<RequestTemplate>();
            this._index = new RequestIndex();
            this._max_requests = 1000;
            this._max_history = max_history;

            if (data_dir == null) {
                var xdg_data_home = Environment.get_variable("XDG_DATA_HOME");
                if (xdg_data_home != null && xdg_data_home.length > 0) {
                    data_dir = GLib.Path.build_filename(xdg_data_home, "sonar");
                } else {
                    data_dir = GLib.Path.build_filename(Environment.get_user_data_dir(), "sonar");
                }
            }

            this._data_dir = File.new_for_path(data_dir);

            try {
                this._data_dir.make_directory_with_parents();
            } catch (Error e) {
                if (e.code != IOError.EXISTS) {
                    warning("Failed to create data directory %s: %s", this._data_dir.get_path(), e.message);
                }
            }

            this._history_file = this._data_dir.get_child("history.json");
            this._templates_file = this._data_dir.get_child("templates.json");
            this._load_history_from_disk();
            this._load_templates_from_disk();
        }

        public string get_data_dir_path() {
            return this._data_dir.get_path();
        }

        public void add_request(WebhookRequest request) {
            this._requests.add(request);
            this._index.add_request(request);
            this._history.insert(0, request);

            while (this._requests.size > this._max_requests) {
                var removed = this._requests.remove_at(0);
                this._index.remove_request(removed);
            }

            this._prune_history_in_memory(this._retention_days, this._max_history);
            this._save_history_to_disk();

            request_added(request);
            history_changed();
        }

        public Gee.List<WebhookRequest> get_requests() {
            return this._requests.read_only_view;
        }

        public Gee.List<WebhookRequest> get_history() {
            return this._history.read_only_view;
        }

        public WebhookRequest? get_request_by_id(string request_id) {
            foreach (var request in this._requests) {
                if (request.id == request_id) {
                    return request;
                }
            }
            return null;
        }

        public WebhookRequest? get_history_request_by_id(string request_id) {
            foreach (var request in this._history) {
                if (request.id == request_id) {
                    return request;
                }
            }
            return null;
        }

        public void update_starred_status(WebhookRequest request) {
            // Re-index request so starred index stays accurate, then persist history
            this._index.remove_request(request);
            this._index.add_request(request);
            this._save_history_to_disk();
            history_changed();
        }

        public void update_request_metadata(WebhookRequest request) {
            this._save_history_to_disk();
            history_changed();
        }

        public void set_retention_policy(int max_days, int max_count) {
            this._retention_days = max_days > 0 ? max_days : 0;
            if (max_count > 0) {
                this._max_history = max_count;
            }
            this.apply_retention_policy(this._retention_days, this._max_history);
        }

        public int apply_retention_policy(int max_days, int max_count) {
            int pruned = this._prune_history_in_memory(max_days, max_count);
            if (pruned > 0) {
                this._save_history_to_disk();
                history_changed();
            }
            return pruned;
        }

        private int _prune_history_in_memory(int max_days, int max_count) {
            int pruned = 0;
            if (max_days > 0) {
                var cutoff = new DateTime.now_local().add_days(-max_days);
                for (int i = this._history.size - 1; i >= 0; i--) {
                    var req = this._history.get(i);
                    if (!req.is_starred && req.timestamp.compare(cutoff) < 0) {
                        this._history.remove_at(i);
                        pruned++;
                    }
                }
            }
            if (max_count > 0 && this._history.size > max_count) {
                for (int i = this._history.size - 1; i >= 0 && this._history.size > max_count; i--) {
                    if (!this._history.get(i).is_starred) {
                        this._history.remove_at(i);
                        pruned++;
                    }
                }
            }
            return pruned;
        }

        public void save_history() {
            this._save_history_to_disk();
        }

        public void clear() {
            this._requests.clear();
            this._index.clear();
            requests_cleared();
        }

        public void clear_history() {
            this._history.clear();
            this._save_history_to_disk();
            history_changed();
        }

        public bool remove_from_history(string request_id) {
            for (int i = 0; i < this._history.size; i++) {
                if (this._history[i].id == request_id) {
                    this._history.remove_at(i);
                    this._save_history_to_disk();
                    history_changed();
                    return true;
                }
            }
            return false;
        }

        public bool restore_from_history(string request_id) {
            for (int i = 0; i < this._history.size; i++) {
                if (this._history[i].id == request_id) {
                    var restored_request = this._history.remove_at(i);
                    this._requests.insert(0, restored_request);
                    this._index.add_request(restored_request);
                    this._save_history_to_disk();
                    history_changed();
                    request_added(restored_request);
                    return true;
                }
            }
            return false;
        }

        public int count() {
            return this._requests.size;
        }

        public int count_history() {
            return this._history.size;
        }

        public int get_total_count() {
            return this._requests.size + this._history.size;
        }

        public Gee.List<WebhookRequest> get_latest(int limit = 10) {
            var result = new Gee.ArrayList<WebhookRequest>();
            int start = int.max(0, this._requests.size - limit);
            for (int i = start; i < this._requests.size; i++) {
                result.add(this._requests[i]);
            }
            return result.read_only_view;
        }

        private void _load_history_from_disk() {
            try {
                if (!this._history_file.query_exists()) {
                    return;
                }

                uint8[] contents;
                this._history_file.load_contents(null, out contents, null);

                var parser = new Json.Parser();
                parser.load_from_data((string) contents);

                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.ARRAY) {
                    return;
                }

                var array = root.get_array();
                array.foreach_element((arr, index, element) => {
                    var request = WebhookRequest.from_json(element);
                    if (request != null) {
                        this._history.add(request);
                    }
                });

                while (this._history.size > this._max_history) {
                    this._history.remove_at(this._history.size - 1);
                }
            } catch (Error e) {
                warning("Failed to load history from disk: %s", e.message);
                this._history.clear();
            }
        }

        private void _save_history_to_disk() {
            var builder = new Json.Builder();
            builder.begin_array();
            foreach (var request in this._history) {
                builder.add_value(request.to_json());
            }
            builder.end_array();

            this._atomic_write_json(this._history_file, "history.json.tmp", builder.get_root());
        }

        public void add_template(RequestTemplate template) {
            this._templates.add(template);
            this._save_templates_to_disk();
            this.template_added(template);
            this.templates_changed();
        }

        public bool update_template(RequestTemplate updated) {
            for (int i = 0; i < this._templates.size; i++) {
                if (this._templates[i].id == updated.id) {
                    this._templates[i] = updated;
                    this._save_templates_to_disk();
                    this.template_updated(updated);
                    this.templates_changed();
                    return true;
                }
            }
            return false;
        }

        public void delete_template(string template_id) {
            for (int i = 0; i < this._templates.size; i++) {
                if (this._templates[i].id == template_id) {
                    this._templates.remove_at(i);
                    this._save_templates_to_disk();
                    this.template_deleted(template_id);
                    this.templates_changed();
                    break;
                }
            }
        }

        public Gee.ArrayList<RequestTemplate> get_templates() {
            return this._templates;
        }

        public RequestTemplate? get_template_by_id(string id) {
            foreach (var template in this._templates) {
                if (template.id == id) {
                    return template;
                }
            }
            return null;
        }

        private void _load_templates_from_disk() {
            if (!this._templates_file.query_exists()) {
                debug("Templates file does not exist yet");
                return;
            }

            try {
                uint8[] contents;
                this._templates_file.load_contents(null, out contents, null);

                var parser = new Json.Parser();
                parser.load_from_data((string) contents);

                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.ARRAY) {
                    warning("Templates file is not a JSON array");
                    return;
                }

                var array = root.get_array();
                array.foreach_element((arr, index, node) => {
                    var template = RequestTemplate.from_json(node);
                    if (template != null) {
                        this._templates.add(template);
                    }
                });

                debug("Loaded %d templates from disk", this._templates.size);
            } catch (Error e) {
                warning("Failed to load templates from disk: %s", e.message);
            }
        }

        private void _save_templates_to_disk() {
            var builder = new Json.Builder();
            builder.begin_array();
            foreach (var template in this._templates) {
                builder.add_value(template.to_json());
            }
            builder.end_array();

            this._atomic_write_json(this._templates_file, "templates.json.tmp", builder.get_root());
        }

        private void _atomic_write_json(File target_file, string tmp_name, Json.Node root_node) {
            try {
                var gen = new Json.Generator();
                gen.set_root(root_node);
                gen.pretty = true;
                gen.indent = 2;

                var json_data = gen.to_data(null);
                var temp_file = this._data_dir.get_child(tmp_name);
                temp_file.replace_contents(json_data.data, null, false,
                                           FileCreateFlags.REPLACE_DESTINATION, null);
                temp_file.move(target_file, FileCopyFlags.OVERWRITE);
            } catch (Error e) {
                warning("Failed to save JSON to %s: %s", target_file.get_path(), e.message);
            }
        }

        public string export_current_requests(ExportFormat format) throws GLib.Error {
            return ExportUtils.export_requests(this._requests, format);
        }

        public string export_history(ExportFormat format) throws GLib.Error {
            return ExportUtils.export_requests(this._history, format);
        }

        public string export_selected_requests(Gee.ArrayList<string> request_ids, ExportFormat format) throws GLib.Error {
            var selected = new Gee.ArrayList<WebhookRequest>();

            foreach (var id in request_ids) {
                foreach (var request in this._requests) {
                    if (request.id == id) {
                        selected.add(request);
                        break;
                    }
                }
                if (selected.size < request_ids.size) {
                    foreach (var request in this._history) {
                        if (request.id == id && !selected.contains(request)) {
                            selected.add(request);
                            break;
                        }
                    }
                }
            }

            return ExportUtils.export_requests(selected, format);
        }

        public string export_starred_requests(ExportFormat format) throws GLib.Error {
            var starred = new Gee.ArrayList<WebhookRequest>();
            foreach (var request in this._history) {
                if (request.is_starred) {
                    starred.add(request);
                }
            }
            return ExportUtils.export_requests(starred, format);
        }

        public void save_export_to_file(string data, string file_path) throws GLib.Error {
            ExportUtils.save_to_file(data, file_path);
        }

        public Gee.ArrayList<WebhookRequest> search(string query) {
            return this._index.search(query);
        }

        public Gee.ArrayList<WebhookRequest> find_by_method(string method) {
            return this._index.find_by_method(method);
        }

        public Gee.ArrayList<WebhookRequest> find_by_path(string path) {
            return this._index.find_by_path(path);
        }

        public Gee.ArrayList<WebhookRequest> find_by_content_type(string content_type) {
            return this._index.find_by_content_type(content_type);
        }

        public Gee.ArrayList<WebhookRequest> get_starred_requests() {
            return this._index.get_starred();
        }

        public HashTable<string, int> get_index_statistics() {
            return this._index.get_statistics();
        }
    }
}
