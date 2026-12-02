"""Interfaz grafica (Tkinter/ttk) para el pipeline LC-MS/MS.

Ventana dedicada, sin navegador ni servidor. Llama a los scripts R existentes
(R/01_preprocess.R y R/02_annotate.R) por subprocess y muestra logs y resultados.
"""
import csv
import os
import queue
import re
import threading
import tkinter as tk
from pathlib import Path
from tkinter import filedialog, messagebox, scrolledtext, ttk

from runner import run_pipeline

PROJECT_ROOT = Path(__file__).resolve().parent.parent
CONFIG_PATH = PROJECT_ROOT / "config" / "config.yml"
RUN_CONFIG = PROJECT_ROOT / "config" / "config_run.yml"
RESULTS_DIR = PROJECT_ROOT / "results"


# ---------- helpers ----------

def _read_text(path):
    try:
        return Path(path).read_text(encoding="utf-8")
    except OSError:
        return ""


def _write_text(path, text):
    Path(path).write_text(text, encoding="utf-8")


def _set_yaml_field(text, section, key, value):
    """Reemplaza 'key: ...' dentro de la seccion 'section:' (indentado)."""
    lines = text.splitlines(keepends=True)
    in_section = False
    for i, line in enumerate(lines):
        if re.match(rf"^{re.escape(section)}:\s*$", line):
            in_section = True
            continue
        if in_section and re.match(r"^[A-Za-z_]+:\s*$", line) and not line.startswith(" "):
            in_section = False
        if in_section and re.match(rf"^\s+{re.escape(key)}:\s*", line):
            # preservar comentario final si existe
            comment = ""
            m = re.search(r"\s+#.*$", line)
            if m:
                comment = m.group(0)
            indent = re.match(r"^(\s+)", line).group(1)
            if value is None:
                new = f"{indent}{key}: null{comment}\n"
            elif isinstance(value, str):
                if value == "":
                    new = f"{indent}{key}: null{comment}\n"
                else:
                    new = f'{indent}{key}: "{value}"{comment}\n'
            else:
                new = f"{indent}{key}: {value}{comment}\n"
            lines[i] = new
            return "".join(lines)
    return text


def _get_yaml_field(text, section, key):
    in_section = False
    for line in text.splitlines():
        if re.match(rf"^{re.escape(section)}:\s*$", line):
            in_section = True
            continue
        if in_section and re.match(r"^[A-Za-z_]+:\s*$", line) and not line.startswith(" "):
            in_section = False
        if in_section:
            m = re.match(rf"^\s+{re.escape(key)}:\s*(.*)$", line)
            if m:
                v = m.group(1).strip()
                # quitar comentario
                v = re.sub(r"\s+#.*$", "", v).strip()
                if v.lower() in ("null", "none", ""):
                    return None
                return v.strip('"').strip("'")
    return None


# ---------- aplicacion ----------

class App(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("Dinora Metabolomica - Pipeline LC-MS/MS")
        self.geometry("900x650")
        self.minsize(700, 500)

        self.log_queue = queue.Queue()
        self.done_event = threading.Event()
        self.running = False

        self.notebook = ttk.Notebook(self)
        self.notebook.pack(fill="both", expand=True, padx=6, pady=6)

        self._build_config_tab()
        self._build_progress_tab()
        self._build_results_tab()

        self._load_config()
        self.after(100, self._poll_log)

    # ---- tab configuracion ----
    def _build_config_tab(self):
        frame = ttk.Frame(self.notebook, padding=10)
        self.notebook.add(frame, text="Configuracion")

        fields = [
            ("data_dir", "Directorio de datos", "tests/data/faahKO"),
            ("metadata", "Metadata CSV (null si no)", None),
            ("fallback_package", "Paquete fallback (null = desactivado)", "faahKO"),
            ("output_dir", "Directorio de salida", "results"),
            ("backend", "Backend paralelo (auto/multicore/snow/serial)", "auto"),
            ("workers", "Workers (null = auto)", None),
            ("ms1_db", "Base de datos MS1 (CSV)", "tests/data/demo_database.csv"),
            ("ms2_lib", "Biblioteca MS2 (MGF, null = omitir)", None),
        ]
        self.vars = {}
        for i, (key, label, default) in enumerate(fields):
            ttk.Label(frame, text=label).grid(row=i, column=0, sticky="w", pady=2)
            var = tk.StringVar(value="" if default is None else str(default))
            self.vars[key] = var
            entry = ttk.Entry(frame, textvariable=var, width=46)
            entry.grid(row=i, column=1, sticky="ew", pady=2, padx=4)
            if key in ("data_dir", "output_dir", "ms1_db", "ms2_lib", "metadata"):
                btn = ttk.Button(frame, text="...", width=3,
                                 command=lambda k=key: self._browse(k))
                btn.grid(row=i, column=2, pady=2)

        frame.columnconfigure(1, weight=1)

        btns = ttk.Frame(frame)
        btns.grid(row=len(fields), column=0, columnspan=3, sticky="w", pady=8)
        ttk.Button(btns, text="Aplicar formulario al YAML",
                   command=self._apply_form).pack(side="left", padx=2)
        ttk.Button(btns, text="Cargar config.yml",
                   command=self._load_config).pack(side="left", padx=2)

        ttk.Label(frame, text="YAML completo (editable):").grid(
            row=len(fields) + 1, column=0, columnspan=3, sticky="w", pady=(8, 2))
        self.yaml_text = scrolledtext.ScrolledText(frame, height=14, wrap="none")
        self.yaml_text.grid(row=len(fields) + 2, column=0, columnspan=3,
                            sticky="nsew", pady=2)
        frame.rowconfigure(len(fields) + 2, weight=1)

    def _browse(self, key):
        if key == "metadata":
            p = filedialog.askopenfilename(title="Metadata CSV",
                                           filetypes=[("CSV", "*.csv"), ("Todos", "*.*")])
        elif key in ("ms1_db",):
            p = filedialog.askopenfilename(title="Base de datos MS1",
                                           filetypes=[("CSV", "*.csv"), ("Todos", "*.*")])
        elif key == "ms2_lib":
            p = filedialog.askopenfilename(title="Biblioteca MS2",
                                           filetypes=[("MGF", "*.mgf"), ("Todos", "*.*")])
        else:
            p = filedialog.askdirectory(title="Seleccionar carpeta")
        if p:
            self.vars[key].set(p)

    def _load_config(self):
        text = _read_text(CONFIG_PATH)
        if not text:
            text = ""
        self.yaml_text.delete("1.0", "end")
        self.yaml_text.insert("1.0", text)
        # poblar formulario
        mapping = {
            "data_dir": ("input", "directory"),
            "metadata": ("input", "metadata"),
            "fallback_package": ("input", "fallback_package"),
            "output_dir": ("output", "dir"),
            "backend": ("parallel", "backend"),
            "workers": ("parallel", "workers"),
            "ms1_db": ("annotation", "database"),
            "ms2_lib": ("annotation", "ms2_library"),
        }
        for key, (sec, k) in mapping.items():
            v = _get_yaml_field(text, sec, k)
            if v is None:
                self.vars[key].set("")
            else:
                self.vars[key].set(str(v))

    def _apply_form(self):
        text = self.yaml_text.get("1.0", "end")
        mapping = {
            "data_dir": ("input", "directory"),
            "metadata": ("input", "metadata"),
            "fallback_package": ("input", "fallback_package"),
            "output_dir": ("output", "dir"),
            "backend": ("parallel", "backend"),
            "workers": ("parallel", "workers"),
            "ms1_db": ("annotation", "database"),
            "ms2_lib": ("annotation", "ms2_library"),
        }
        for key, (sec, k) in mapping.items():
            raw = self.vars[key].get().strip()
            if raw == "":
                text = _set_yaml_field(text, sec, k, None)
            elif key == "workers":
                try:
                    text = _set_yaml_field(text, sec, k, int(raw))
                except ValueError:
                    text = _set_yaml_field(text, sec, k, raw)
            else:
                text = _set_yaml_field(text, sec, k, raw)
        self.yaml_text.delete("1.0", "end")
        self.yaml_text.insert("1.0", text)

    # ---- tab progreso ----
    def _build_progress_tab(self):
        frame = ttk.Frame(self.notebook, padding=10)
        self.notebook.add(frame, text="Progreso")

        btns = ttk.Frame(frame)
        btns.pack(fill="x", pady=4)
        self.run_btn = ttk.Button(btns, text="Ejecutar pipeline", command=self._start_run)
        self.run_btn.pack(side="left", padx=2)
        ttk.Button(btns, text="Limpiar log", command=self._clear_log).pack(side="left", padx=2)
        ttk.Button(btns, text="Abrir carpeta de resultados",
                   command=self._open_results).pack(side="left", padx=2)

        self.progress = ttk.Progressbar(frame, mode="indeterminate")
        self.progress.pack(fill="x", pady=4)

        self.log = scrolledtext.ScrolledText(frame, height=24, wrap="word",
                                            state="disabled", font=("Monospace", 9))
        self.log.pack(fill="both", expand=True)

    def _clear_log(self):
        self.log.configure(state="normal")
        self.log.delete("1.0", "end")
        self.log.configure(state="disabled")

    def _open_results(self):
        path = self.vars["output_dir"].get().strip() or "results"
        target = (PROJECT_ROOT / path) if not Path(path).is_absolute() else Path(path)
        if not target.exists():
            messagebox.showinfo("Resultados", f"No existe la carpeta: {target}")
            return
        try:
            if sys.platform == "win32":
                os.startfile(str(target))
            elif sys.platform == "darwin":
                subprocess.Popen(["open", str(target)])
            else:
                subprocess.Popen(["xdg-open", str(target)])
        except Exception as e:
            messagebox.showerror("Error", str(e))

    def _start_run(self):
        if self.running:
            return
        self._apply_form()
        text = self.yaml_text.get("1.0", "end")
        _write_text(RUN_CONFIG, text)

        self.running = True
        self.run_btn.configure(state="disabled")
        self.progress.start(10)
        self.done_event.clear()
        self._log_write(">> Iniciando pipeline...\n")
        threading.Thread(target=run_pipeline,
                         args=(RUN_CONFIG, self.log_queue, self.done_event),
                         daemon=True).start()
        self.after(200, self._wait_done)

    def _wait_done(self):
        if self.done_event.is_set():
            self.running = False
            self.run_btn.configure(state="normal")
            self.progress.stop()
            self._refresh_results()
        else:
            self.after(200, self._wait_done)

    def _log_write(self, msg):
        self.log.configure(state="normal")
        self.log.insert("end", msg)
        self.log.see("end")
        self.log.configure(state="disabled")

    def _poll_log(self):
        try:
            while True:
                line = self.log_queue.get_nowait()
                self._log_write(line)
        except queue.Empty:
            pass
        self.after(100, self._poll_log)

    # ---- tab resultados ----
    def _build_results_tab(self):
        frame = ttk.Frame(self.notebook, padding=10)
        self.notebook.add(frame, text="Resultados")

        top = ttk.Frame(frame)
        top.pack(fill="x", pady=4)
        ttk.Button(top, text="Actualizar", command=self._refresh_results).pack(side="left", padx=2)
        ttk.Label(top, text="CSV:").pack(side="left", padx=(10, 2))
        self.csv_var = tk.StringVar()
        self.csv_combo = ttk.Combobox(top, textvariable=self.csv_var, state="readonly", width=30)
        self.csv_combo.pack(side="left", padx=2)
        self.csv_combo.bind("<<ComboboxSelected>>", lambda e: self._show_csv())

        self.img_var = tk.StringVar()
        ttk.Label(top, text="Imagen:").pack(side="left", padx=(10, 2))
        self.img_combo = ttk.Combobox(top, textvariable=self.img_var, state="readonly", width=30)
        self.img_combo.pack(side="left", padx=2)
        self.img_combo.bind("<<ComboboxSelected>>", lambda e: self._show_image())

        self._layout_modes = ["horizontal", "vertical", "manual"]
        self._layout_labels = {
            "horizontal": "Layout: Horizontal 50/50",
            "vertical": "Layout: Vertical 50/50",
            "manual": "Layout: Manual (dwindle)",
        }
        self._layout_idx = 0
        self.layout_btn = ttk.Button(top, text=self._layout_labels["horizontal"],
                                     command=self._cycle_layout)
        self.layout_btn.pack(side="right", padx=2)

        self.results_body = ttk.Frame(frame)
        self.results_body.pack(fill="both", expand=True, pady=4)

        self.pw = None
        self.table_frame = None
        self.img_frame = None
        self.tree = None
        self.img_label = None
        self._csv_files = []
        self._img_files = []
        self.csv_name_label = None
        self.img_name_label = None
        self.csv_nav_frame = None
        self.img_nav_frame = None
        self._apply_layout()
        self._refresh_results()

    def _build_results_panes(self, parent):
        table_frame = ttk.Frame(parent)
        tree = ttk.Treeview(table_frame, show="headings")
        vsb = ttk.Scrollbar(table_frame, orient="vertical", command=tree.yview)
        hsb = ttk.Scrollbar(table_frame, orient="horizontal", command=tree.xview)
        tree.configure(yscrollcommand=vsb.set, xscrollcommand=hsb.set)
        tree.grid(row=0, column=0, sticky="nsew")
        vsb.grid(row=0, column=1, sticky="ns")
        hsb.grid(row=1, column=0, sticky="ew")
        table_frame.rowconfigure(0, weight=1)
        table_frame.columnconfigure(0, weight=1)

        csv_name = ttk.Label(table_frame, text="", anchor="center")
        csv_name.grid(row=2, column=0, columnspan=2, sticky="ew", pady=(4, 0))
        csv_nav = ttk.Frame(table_frame)
        csv_nav.grid(row=3, column=0, columnspan=2, pady=(2, 0))

        img_frame = ttk.Frame(parent)
        img_label = ttk.Label(img_frame, text="Selecciona una imagen.", anchor="center")
        img_label.pack(fill="both", expand=True)
        img_name = ttk.Label(img_frame, text="", anchor="center")
        img_name.pack(fill="x", pady=(4, 0))
        img_nav = ttk.Frame(img_frame)
        img_nav.pack(pady=(2, 0))

        self.table_frame = table_frame
        self.tree = tree
        self.img_frame = img_frame
        self.img_label = img_label
        self.csv_name_label = csv_name
        self.img_name_label = img_name
        self.csv_nav_frame = csv_nav
        self.img_nav_frame = img_nav
        return table_frame, img_frame

    def _cycle_layout(self):
        self._layout_idx = (self._layout_idx + 1) % len(self._layout_modes)
        self._apply_layout()

    def _apply_layout(self):
        mode = self._layout_modes[self._layout_idx]
        self.layout_btn.configure(text=self._layout_labels[mode])

        if self.pw is not None:
            try:
                self.pw.unbind("<Configure>")
            except Exception:
                pass
            self.pw.destroy()
            self.pw = None

        orient = tk.VERTICAL if mode == "vertical" else tk.HORIZONTAL
        self.pw = ttk.PanedWindow(self.results_body, orient=orient)
        self.pw.pack(fill="both", expand=True)

        table_frame, img_frame = self._build_results_panes(self.pw)
        self.pw.add(table_frame, weight=1)
        self.pw.add(img_frame, weight=1)

        if mode in ("horizontal", "vertical"):
            self.pw.bind("<Configure>", lambda e, m=mode: self._enforce_50(m))
            self.after(60, lambda m=mode: self._enforce_50(m))

        # restaurar contenido (varios intentos por si el layout aun no tiene tamano)
        self.after(10, self._restore_results_view)
        self.after(150, self._restore_results_view)
        self.after(500, self._restore_results_view)

    def _restore_results_view(self):
        # repoblar tabla e imagen segun seleccion actual
        if self.csv_var.get():
            self._show_csv()
        if self.img_var.get():
            self._show_image()

    def _enforce_50(self, mode):
        if not self.pw or not self.pw.winfo_exists():
            return
        if self._layout_modes[self._layout_idx] != mode:
            return
        try:
            size = self.pw.winfo_width() if mode == "horizontal" else self.pw.winfo_height()
            if size <= 20:
                return
            target = size // 2
            current = self.pw.sashpos(0)
            if abs(current - target) > 2:
                self.pw.sashpos(0, target)
        except Exception:
            pass

    # ---- navegacion de archivos ----
    def _file_list(self, kind):
        return self._csv_files if kind == "csv" else self._img_files

    def _current_name(self, kind):
        return self.csv_var.get() if kind == "csv" else self.img_var.get()

    def _set_current_name(self, kind, name):
        if kind == "csv":
            self.csv_var.set(name)
        else:
            self.img_var.set(name)

    def _current_index(self, kind):
        files = self._file_list(kind)
        name = self._current_name(kind)
        for i, p in enumerate(files):
            if p.name == name:
                return i
        return -1

    def _select_index(self, kind, idx):
        files = self._file_list(kind)
        if not files:
            return
        idx = max(0, min(idx, len(files) - 1))
        self._set_current_name(kind, files[idx].name)
        if kind == "csv":
            self._show_csv()
        else:
            self._show_image()
        self._update_nav(kind)

    def _step_file(self, kind, delta):
        idx = self._current_index(kind)
        files = self._file_list(kind)
        if not files:
            return
        if idx < 0:
            idx = 0
        self._select_index(kind, idx + delta)

    def _update_nav(self, kind):
        nav = self.csv_nav_frame if kind == "csv" else self.img_nav_frame
        name_label = self.csv_name_label if kind == "csv" else self.img_name_label
        if nav is None or not nav.winfo_exists():
            return
        for w in nav.winfo_children():
            w.destroy()

        files = self._file_list(kind)
        idx = self._current_index(kind)
        name = self._current_name(kind)
        if name_label is not None and name_label.winfo_exists():
            name_label.configure(text=name if name else "(sin archivos)")

        if not files:
            ttk.Label(nav, text="Sin archivos").pack()
            return

        prev_btn = ttk.Button(nav, text="<", width=3, command=lambda k=kind: self._step_file(k, -1))
        prev_btn.pack(side="left", padx=2)
        if idx <= 0:
            prev_btn.state(["disabled"])

        # paginas: mostrar todas si pocas, si no compactar
        pages = list(range(len(files)))
        if len(pages) > 7:
            keep = {0, len(pages) - 1, idx - 1, idx, idx + 1}
            pages = [p for p in pages if p in keep]
        last = None
        for p in pages:
            if last is not None and p - last > 1:
                ttk.Label(nav, text="...").pack(side="left", padx=2)
            label = str(p + 1)
            if p == idx:
                lbl = ttk.Label(nav, text=label)
            else:
                lbl = ttk.Label(nav, text=label, foreground="#1a73e8", cursor="hand2")
                lbl.bind("<Button-1>", lambda e, k=kind, i=p: self._select_index(k, i))
            lbl.pack(side="left", padx=4)
            last = p

        next_btn = ttk.Button(nav, text=">", width=3, command=lambda k=kind: self._step_file(k, 1))
        next_btn.pack(side="left", padx=2)
        if idx >= len(files) - 1:
            next_btn.state(["disabled"])

    def _refresh_results(self):
        out = self.vars["output_dir"].get().strip() or "results"
        target = (PROJECT_ROOT / out) if not Path(out).is_absolute() else Path(out)
        csvs = sorted(target.glob("*.csv")) if target.exists() else []
        imgs = sorted((target / "plots").glob("*.png")) if (target / "plots").exists() else []
        self._csv_files = csvs
        self._img_files = imgs
        self.csv_combo["values"] = [p.name for p in csvs]
        self.img_combo["values"] = [p.name for p in imgs]

        cur_csv = self.csv_var.get()
        if csvs and cur_csv not in [p.name for p in csvs]:
            self.csv_var.set(csvs[0].name)
        if not csvs:
            self.csv_var.set("")
            self._clear_csv()
        elif self.csv_var.get():
            self._show_csv()
        self._update_nav("csv")

        cur_img = self.img_var.get()
        if imgs and cur_img not in [p.name for p in imgs]:
            self.img_var.set(imgs[0].name)
        if not imgs:
            self.img_var.set("")
            self._clear_image()
        elif self.img_var.get():
            self._show_image()
        self._update_nav("img")

    def _clear_csv(self):
        if self.tree is None or not self.tree.winfo_exists():
            return
        self.tree.delete(*self.tree.get_children())
        self.tree["columns"] = []

    def _show_csv(self):
        name = self.csv_var.get()
        if not name:
            self._clear_csv()
            self._update_nav("csv")
            return
        out = self.vars["output_dir"].get().strip() or "results"
        target = (PROJECT_ROOT / out) if not Path(out).is_absolute() else Path(out)
        path = target / name
        if not path.exists():
            return
        # limpiar tabla
        for col in self.tree["columns"]:
            self.tree.heading(col, text="")
        self.tree.delete(*self.tree.get_children())
        with path.open(newline="", encoding="utf-8") as f:
            reader = csv.reader(f)
            rows = list(reader)
        if not rows:
            return
        header = rows[0]
        self.tree["columns"] = header
        for h in header:
            self.tree.heading(h, text=h)
            self.tree.column(h, width=110, minwidth=60)
        for r in rows[1:201]:
            self.tree.insert("", "end", values=r)
        self._update_nav("csv")

    def _clear_image(self):
        if self.img_label is None or not self.img_label.winfo_exists():
            return
        self.img_label.configure(image="", text="Selecciona una imagen.")
        self.img_label.image = None

    def _show_image(self):
        name = self.img_var.get()
        if not name:
            self._clear_image()
            self._update_nav("img")
            return
        out = self.vars["output_dir"].get().strip() or "results"
        target = (PROJECT_ROOT / out) if not Path(out).is_absolute() else Path(out)
        path = target / "plots" / name
        if not path.exists():
            return
        try:
            img = tk.PhotoImage(file=str(path))
            w, h = img.width(), img.height()
            max_w = max(200, self.img_frame.winfo_width() - 20)
            max_h = max(200, self.img_frame.winfo_height() - 20)
            factor = max(1, (w + max_w - 1) // max_w, (h + max_h - 1) // max_h)
            if factor > 1:
                img = img.subsample(factor, factor)
            self.img_label.configure(image=img, text="")
            self.img_label.image = img
        except Exception as e:
            self.img_label.configure(image="", text=f"No se pudo cargar: {e}")
        self._update_nav("img")


def main():
    app = App()
    app.mainloop()


if __name__ == "__main__":
    main()
