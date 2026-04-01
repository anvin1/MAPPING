import sys
import os
import json
import subprocess
import time
from pathlib import Path
from PyQt5.QtWidgets import (QApplication, QMainWindow, QVBoxLayout, QHBoxLayout, QWidget, QPushButton,
                             QFileDialog, QLabel, QLineEdit, QMessageBox, QTextEdit, QGroupBox, QFormLayout,
                             QComboBox)
from PyQt5.QtCore import QTimer, QFileSystemWatcher, Qt, pyqtSignal, QThread
from PyQt5.QtGui import QFont

class LogWorker(QThread):
    log_signal = pyqtSignal(str)

    def __init__(self, script_path):
        super().__init__()
        self.script_path = Path(script_path)

    def run(self):
        if not self.script_path.exists():
            self.log_signal.emit(f"ERROR: Cannot find zed_receiver2.py at:\n{self.script_path}")
            return

        cwd = r"D:\An\DetAny3D"
        cmd = [sys.executable, "-u", str(self.script_path)]
        env = os.environ.copy()
        env["PYTHONPATH"] = cwd + os.pathsep + env.get("PYTHONPATH", "")

        self.log_signal.emit(f"Working directory set to: {cwd}")
        self.log_signal.emit(f"Launching receiver with:\n{' '.join(cmd)}")

        try:
            proc = subprocess.Popen(
                cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                cwd=cwd,
                env=env,
                creationflags=subprocess.CREATE_NEW_CONSOLE
            )
            for line in proc.stdout:
                self.log_signal.emit(line.strip())
            proc.wait()
        except Exception as e:
            self.log_signal.emit(f"Receiver error: {e}")


class RGBDToUnityApp(QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("RGB-D Live Online Mapping → Unity (Clean Restart on Update)")
        self.setGeometry(100, 100, 720, 780)

        widget = QWidget()
        self.setCentralWidget(widget)
        layout = QVBoxLayout(widget)

        # ── Configuration ─────────────────────────────────────
        config_group = QGroupBox("Configuration")
        config_layout = QFormLayout(config_group)

        self.case_combo = QComboBox()
        self.case_combo.addItems(["Container", "Warehouse"])
        self.case_combo.currentTextChanged.connect(self.update_case)
        config_layout.addRow("Case:", self.case_combo)

        self.unity_edit = QLineEdit(placeholderText="Unity .exe path")
        btn_unity = QPushButton("Browse Unity Build")
        btn_unity.clicked.connect(lambda: self.browse_file(self.unity_edit, "*.exe"))
        hbox = QHBoxLayout()
        hbox.addWidget(self.unity_edit)
        hbox.addWidget(btn_unity)
        config_layout.addRow("Unity Executable:", hbox)

        self.json_edit = QLineEdit(placeholderText="world_3d_map.json (auto-filled)")
        btn_json = QPushButton("Browse JSON")
        btn_json.clicked.connect(lambda: self.browse_file(self.json_edit, "*.json"))
        hbox_json = QHBoxLayout()
        hbox_json.addWidget(self.json_edit)
        hbox_json.addWidget(btn_json)
        config_layout.addRow("Current JSON:", hbox_json)

        layout.addWidget(config_group)

        # ── Buttons ───────────────────────────────────────────
        btn_save = QPushButton("Save Config")
        btn_save.clicked.connect(self.save_config)
        btn_load = QPushButton("Load Config")
        btn_load.clicked.connect(self.load_config)
        hbox_btns = QHBoxLayout()
        hbox_btns.addWidget(btn_save)
        hbox_btns.addWidget(btn_load)
        layout.addLayout(hbox_btns)

        self.live_btn = QPushButton("Start Live Stream & Launch Unity")
        self.live_btn.clicked.connect(self.start_live_stream)
        self.live_btn.setStyleSheet("background-color: #4CAF50; color: white; font-weight: bold;")
        layout.addWidget(self.live_btn)

        self.stop_btn = QPushButton("Stop Live Stream")
        self.stop_btn.clicked.connect(self.stop_live_stream)
        layout.addWidget(self.stop_btn)

        # ── Status label ──────────────────────────────────────
        self.status_label = QLabel("Status: Idle")
        self.status_label.setStyleSheet("color: gray; font-style: italic;")
        layout.addWidget(self.status_label)

        # ── Logs ──────────────────────────────────────────────
        self.log_text = QTextEdit(readOnly=True)
        self.log_text.setMaximumHeight(320)
        font = QFont("Courier", 9)
        self.log_text.setFont(font)
        layout.addWidget(QLabel("Live Logs:"))
        layout.addWidget(self.log_text)

        # ── Defaults ──────────────────────────────────────────
        self.current_case = "Container"
        self.unity_default_dict = {
            "Container": r"C:\ContainerProject\MyProject.exe",
            "Warehouse": r"C:\MyApp\Warehouse_KULS.exe"
        }
        self.unity_edit.setText(self.unity_default_dict[self.current_case])

        # ── Runtime state ─────────────────────────────────────
        self.receiver_worker = None
        self.unity_process = None
        self.json_path = Path(r"C:\online_map_output\world_3d_map.json")
        self.last_restart_time = 0

        # Watch the output directory
        self.watcher = QFileSystemWatcher(self)
        self.watcher.directoryChanged.connect(self.on_directory_changed)
        self.watcher.addPath(str(self.json_path.parent))

        self.log_text.append(f"GUI started with Python: {sys.executable}")
        self.log_text.append(f"Watching JSON directory: {self.json_path.parent}")

    def update_case(self, case):
        self.current_case = case
        self.unity_edit.setText(self.unity_default_dict.get(case, ""))

    def browse_file(self, edit, filter_):
        file = QFileDialog.getOpenFileName(self, "Select File", filter=filter_)[0]
        if file:
            edit.setText(file)

    def save_config(self):
        config = {'case': self.current_case, 'unity': self.unity_edit.text()}
        with open(f"config_{self.current_case.lower()}_live.json", "w") as f:
            json.dump(config, f)
        QMessageBox.information(self, "Saved", "Config saved.")

    def load_config(self):
        try:
            with open(f"config_{self.current_case.lower()}_live.json", "r") as f:
                config = json.load(f)
            self.case_combo.setCurrentText(config.get('case', 'Container'))
            self.unity_edit.setText(config.get('unity', ''))
            QMessageBox.information(self, "Loaded", "Config loaded.")
        except FileNotFoundError:
            QMessageBox.warning(self, "Error", "Config file not found.")

    def start_live_stream(self):
        if self.receiver_worker and self.receiver_worker.isRunning():
            QMessageBox.warning(self, "Already Running", "Live receiver is already active.")
            return

        script_path = r"D:\An\DetAny3D\2026_ONLINEMAP\zed_receiver2.py"
        self.log_text.clear()
        self.log_text.append("Starting live TCP receiver...")
        self.status_label.setText("Status: Receiver starting...")
        self.status_label.setStyleSheet("color: orange; font-style: italic;")

        self.receiver_worker = LogWorker(script_path)
        self.receiver_worker.log_signal.connect(self.update_log)
        self.receiver_worker.start()

        QTimer.singleShot(4000, self.launch_unity_once)

    def update_log(self, message):
        self.log_text.append(message)
        self.log_text.verticalScrollBar().setValue(self.log_text.verticalScrollBar().maximum())

    def launch_unity_once(self):
        unity_exe = self.unity_edit.text()
        if not os.path.exists(unity_exe):
            QMessageBox.warning(self, "Error",
                f"Unity executable not found:\n{unity_exe}\n\nPlease use Browse to select the correct .exe")
            return

        self.json_edit.setText(str(self.json_path))
        self._restart_unity_process()

    def _restart_unity_process(self):
        now = int(time.time() * 1000)
        if now - self.last_restart_time < 2000:
            return
        self.last_restart_time = now

        if self.unity_process and self.unity_process.poll() is None:
            try:
                subprocess.call(['taskkill', '/F', '/T', '/PID', str(self.unity_process.pid)])
                self.log_text.append("Previous Unity instance force-terminated.")
            except Exception as e:
                self.log_text.append(f"taskkill failed: {e}")
            self.unity_process.wait()

        # ← NEW: give Windows time to fully release the old process
        time.sleep(1.0)

        try:
            self.unity_process = subprocess.Popen(
                [self.unity_edit.text(), "-json", str(self.json_path)]
            )
            self.log_text.append(f"Unity restarted with fresh map: {self.json_path.name}")
            self.status_label.setText("Status: Live – Unity running (clean map)")
            self.status_label.setStyleSheet("color: green; font-style: italic;")
        except Exception as e:
            QMessageBox.critical(self, "Launch Failed", str(e))

    def on_directory_changed(self, dir_path):
        if self.json_path.exists():
            self.log_text.append(f"[{int(time.time()*1000)}] world_3d_map.json updated → restarting Unity with clean map")
            QTimer.singleShot(300, self._restart_unity_process)

    def stop_live_stream(self):
        if self.unity_process and self.unity_process.poll() is None:
            try:
                subprocess.call(['taskkill', '/F', '/T', '/PID', str(self.unity_process.pid)])
                self.log_text.append("Unity process stopped.")
            except Exception:
                self.unity_process.terminate()
                self.unity_process.wait()

        if self.receiver_worker and self.receiver_worker.isRunning():
            self.receiver_worker.quit()
            self.log_text.append("Live receiver stopped.")

        self.watcher.removePaths(self.watcher.files())
        self.watcher.removePaths(self.watcher.directories())
        self.status_label.setText("Status: Stopped")
        self.status_label.setStyleSheet("color: red; font-style: italic;")
        QMessageBox.information(self, "Stopped", "Live stream stopped.")

    def closeEvent(self, event):
        self.stop_live_stream()
        event.accept()


if __name__ == "__main__":
    app = QApplication(sys.argv)
    app.setStyle('Fusion')
    win = RGBDToUnityApp()
    win.show()
    sys.exit(app.exec_())
