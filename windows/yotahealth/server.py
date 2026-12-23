"""Local web server + websocket bridge between the browser dashboard and the
OBD backend. All Bluetooth work happens here in Python; the browser is just the UI.
"""
from __future__ import annotations

import asyncio
import json
import os
import sys
import webbrowser
from typing import Optional, Set

from aiohttp import web, WSMsgType

from . import __version__
from .obd import pids, ble
from .obd.elm import OBDError
from .obd.service import OBDService
from .obd.transport import SimulatedTransport
from .knowledge import dtc_db, vehicles, health
from .ai import research
from .store import Store


def _web_dir() -> str:
    # PyInstaller unpacks bundled data to sys._MEIPASS.
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
    for cand in (os.path.join(base, "web"), os.path.join(os.path.dirname(base), "web")):
        if os.path.isdir(cand):
            return cand
    return os.path.join(base, "web")


class AppServer:
    def __init__(self) -> None:
        self.store = Store()
        self.service: Optional[OBDService] = None
        self.transport = None
        self.is_demo = False
        self.clients: Set[web.WebSocketResponse] = set()
        self.poll_task: Optional[asyncio.Task] = None
        self.poll_pids = list(pids.DEFAULT_LIVE)
        self.busy = False  # serialize commands that monopolize the adapter

    # ---- broadcast --------------------------------------------------------

    async def broadcast(self, msg: dict) -> None:
        dead = []
        for ws in self.clients:
            try:
                await ws.send_json(msg)
            except Exception:
                dead.append(ws)
        for ws in dead:
            self.clients.discard(ws)

    # ---- connection -------------------------------------------------------

    @property
    def connected(self) -> bool:
        return self.service is not None and self.transport is not None and self.transport.is_connected

    async def _finish_connect(self, protocol: str, ws) -> None:
        await ws.send_json({"type": "status", "text": "Talking to the vehicle "
                            "(older Toyotas can take 10-30 seconds)..."})
        await self.service.initialize(protocol)
        await ws.send_json({"type": "status", "text": "Reading supported data..."})
        await self.service.load_supported_pids()
        vin = await self.service.read_vin()
        if vin:
            self.service.vin = vin
        volt = await self.service.read_voltage()
        info = {"protocol": self.service.protocol_name, "is_can": self.service.is_can,
                "supported": sorted(self.service.supported), "vin": self.service.vin,
                "voltage": volt, "demo": self.is_demo}
        await self.broadcast({"type": "connected", "info": info})

    async def cmd_connect(self, data, ws) -> None:
        await self.stop_polling()
        settings = self.store.settings()
        protocol = data.get("protocol") or settings.get("protocol", "0")
        try:
            if data.get("demo"):
                self.is_demo = True
                self.transport = SimulatedTransport()
            else:
                address = data.get("address")
                if not address:
                    raise OBDError("No adapter selected.")
                await ws.send_json({"type": "status", "text": f"Connecting to {data.get('name', address)}..."})
                self.is_demo = False
                self.transport = await ble.BLETransport.connect(address)
            self.service = OBDService(self.transport)
            await self._finish_connect(protocol, ws)
        except Exception as e:
            await self._teardown()
            await self.broadcast({"type": "connect_failed", "error": str(e)})

    async def cmd_scan_devices(self, data, ws) -> None:
        try:
            await ws.send_json({"type": "status", "text": "Scanning for Bluetooth adapters..."})
            devices = await ble.scan(timeout=float(data.get("timeout", 8)))
            await ws.send_json({"type": "devices", "devices": devices})
        except Exception as e:
            await ws.send_json({"type": "devices", "devices": [], "error": str(e)})

    async def _teardown(self) -> None:
        await self.stop_polling()
        if self.transport is not None:
            try:
                await self.transport.disconnect()
            except Exception:
                pass
        self.transport = None
        self.service = None
        self.is_demo = False

    async def cmd_disconnect(self, data, ws) -> None:
        await self._teardown()
        await self.broadcast({"type": "disconnected"})

    # ---- live polling -----------------------------------------------------

    async def cmd_live_start(self, data, ws) -> None:
        if not self.connected:
            return
        want = data.get("pids")
        if want:
            self.poll_pids = [p for p in want if isinstance(p, int)]
        await self.start_polling()

    async def start_polling(self) -> None:
        await self.stop_polling()
        self.poll_task = asyncio.create_task(self._poll_loop())

    async def stop_polling(self) -> None:
        if self.poll_task:
            self.poll_task.cancel()
            try:
                await self.poll_task
            except (asyncio.CancelledError, Exception):
                pass
            self.poll_task = None

    async def _poll_loop(self) -> None:
        tick = 0
        try:
            while self.connected:
                if self.busy:
                    await asyncio.sleep(0.2)
                    continue
                values = {}
                order = self.poll_pids if not self.service.supported else \
                    [p for p in self.poll_pids if p in self.service.supported]
                for pid in order:
                    if self.busy or not self.connected:
                        break
                    v = await self.service.read(pid)
                    if v is not None:
                        values[pid] = v
                volt = None
                tick += 1
                if tick % 4 == 0:
                    volt = await self.service.read_voltage()
                await self.broadcast({"type": "live", "values": {str(k): v for k, v in values.items()},
                                      "voltage": volt})
                await asyncio.sleep(0.05)
        except asyncio.CancelledError:
            pass
        except Exception as e:
            await self.broadcast({"type": "status", "text": f"Live data stopped: {e}"})

    # ---- codes ------------------------------------------------------------

    async def cmd_scan_codes(self, data, ws) -> None:
        if not self.connected:
            return
        self.busy = True
        try:
            stored = await self.service.read_dtcs(0x03)
            pending = await self.service.read_dtcs(0x07)
            try:
                permanent = await self.service.read_dtcs(0x0A)
            except Exception:
                permanent = []
            engine = self.store.active_vehicle().get("engine", "3rz")
            def pack(codes):
                return [dtc_db.info_for(c, engine) for c in codes]
            self.store.add_scan(self.store.active_vehicle().get("id", ""), stored, pending)
            await self.broadcast({"type": "codes", "stored": pack(stored), "pending": pack(pending),
                                  "permanent": pack(permanent)})
        except Exception as e:
            await self.broadcast({"type": "error", "text": str(e)})
        finally:
            self.busy = False

    async def cmd_clear_codes(self, data, ws) -> None:
        if not self.connected:
            return
        self.busy = True
        try:
            ok = await self.service.clear_dtcs()
            await self.broadcast({"type": "cleared", "ok": ok})
        except Exception as e:
            await self.broadcast({"type": "error", "text": str(e)})
        finally:
            self.busy = False

    async def cmd_freeze(self, data, ws) -> None:
        if not self.connected:
            return
        self.busy = True
        try:
            ff = await self.service.freeze_frame()
            await ws.send_json({"type": "freeze", "data": ff})
        finally:
            self.busy = False

    async def cmd_readiness(self, data, ws) -> None:
        if not self.connected:
            return
        self.busy = True
        try:
            rd = await self.service.readiness()
            await ws.send_json({"type": "readiness", "data": rd})
        finally:
            self.busy = False

    # ---- health -----------------------------------------------------------

    async def cmd_health(self, data, ws) -> None:
        if not self.connected:
            return
        self.busy = True
        try:
            await self.stop_polling()
            loop = asyncio.get_event_loop()
            last = [0.0]

            def progress(p):
                # Throttle progress broadcasts to ~10/sec.
                if p - last[0] >= 0.02 or p >= 1.0:
                    last[0] = p
                    asyncio.run_coroutine_threadsafe(
                        self.broadcast({"type": "health_progress", "value": p}), loop)

            duration = float(data.get("duration", 45))
            col = await self.service.run_health_check(duration, progress)
            if col.total_samples == 0:
                await self.broadcast({"type": "error", "text": "No sensor data came back. Check the connection."})
                return
            stored = await self.service.read_dtcs(0x03)
            pending = await self.service.read_dtcs(0x07)
            readiness = await self.service.readiness()
            v = self.store.active_vehicle()
            maint = vehicles.maintenance_status(v.get("engine", "3rz"), int(v.get("odometer", 0)),
                                                self.store.records_for(v.get("id", "")))
            has_history = len(self.store.records_for(v.get("id", ""))) > 0
            imperial = self.store.settings().get("units", "imperial") == "imperial"
            report = health.evaluate(col, stored, pending, readiness, v.get("engine", "3rz"),
                                     maint, has_history, imperial)
            await self.broadcast({"type": "health", "report": report})
        except Exception as e:
            await self.broadcast({"type": "error", "text": str(e)})
        finally:
            self.busy = False

    # ---- AI research ------------------------------------------------------

    async def cmd_research(self, data, ws) -> None:
        code = (data.get("code") or "").upper()
        v = self.store.active_vehicle()
        info = dtc_db.info_for(code, v.get("engine", "3rz"))
        await ws.send_json({"type": "research_start", "code": code})
        result = await research.research_code(code, info, v, self.store.settings())
        result["type"] = "research"
        result["code"] = code
        await ws.send_json(result)

    # ---- garage / settings / state ---------------------------------------

    def _full_state(self) -> dict:
        snap = self.store.snapshot()
        v = self.store.active_vehicle()
        engine = v.get("engine", "3rz")
        snap["maintenance"] = vehicles.maintenance_status(
            engine, int(v.get("odometer", 0)), self.store.records_for(v.get("id", "")))
        snap["known_issues"] = vehicles.known_issues(engine, v.get("model", ""))
        snap["scan_history"] = self.store.scans_for(v.get("id", ""))
        snap["tips"] = vehicles.GENERAL_TIPS
        snap["engines"] = {k: val["label"] for k, val in vehicles.ENGINES.items()}
        snap["pid_catalog"] = [{"id": p.id, "name": p.name, "short": p.short, "unit": p.unit}
                               for p in pids.ALL]
        snap["version"] = __version__
        snap["connected"] = self.connected
        snap["demo"] = self.is_demo
        return snap

    async def send_state(self, ws) -> None:
        await ws.send_json({"type": "state", "state": self._full_state()})

    async def cmd_set_active(self, data, ws):
        self.store.set_active(data.get("id", ""))
        await self.send_state(ws)

    async def cmd_update_vehicle(self, data, ws):
        self.store.update_vehicle(data.get("id", ""), data.get("fields", {}))
        await self.send_state(ws)

    async def cmd_add_vehicle(self, data, ws):
        self.store.add_vehicle()
        await self.send_state(ws)

    async def cmd_remove_vehicle(self, data, ws):
        self.store.remove_vehicle(data.get("id", ""))
        await self.send_state(ws)

    async def cmd_mark_service(self, data, ws):
        v = self.store.active_vehicle()
        self.store.add_record(v.get("id", ""), data.get("item_id", ""), int(v.get("odometer", 0)))
        await self.send_state(ws)

    async def cmd_settings(self, data, ws):
        if data.get("clear_api_key"):
            self.store.clear_api_key()
        self.store.update_settings(data.get("fields", {}))
        await self.send_state(ws)

    async def cmd_dtc_info(self, data, ws):
        v = self.store.active_vehicle()
        await ws.send_json({"type": "dtc_info",
                            "info": dtc_db.info_for((data.get("code") or "").upper(), v.get("engine", "3rz"))})

    # ---- dispatch ---------------------------------------------------------

    HANDLERS = {
        "scan_devices": "cmd_scan_devices", "connect": "cmd_connect", "disconnect": "cmd_disconnect",
        "live_start": "cmd_live_start", "scan_codes": "cmd_scan_codes", "clear_codes": "cmd_clear_codes",
        "freeze": "cmd_freeze", "readiness": "cmd_readiness", "health": "cmd_health",
        "research": "cmd_research", "set_active": "cmd_set_active", "update_vehicle": "cmd_update_vehicle",
        "mark_service": "cmd_mark_service", "settings": "cmd_settings", "dtc_info": "cmd_dtc_info",
        "add_vehicle": "cmd_add_vehicle", "remove_vehicle": "cmd_remove_vehicle",
    }

    async def ws_handler(self, request: web.Request) -> web.WebSocketResponse:
        ws = web.WebSocketResponse(heartbeat=30)
        await ws.prepare(request)
        self.clients.add(ws)
        await self.send_state(ws)
        if self.connected:
            await ws.send_json({"type": "connected", "info": {
                "protocol": self.service.protocol_name, "is_can": self.service.is_can,
                "supported": sorted(self.service.supported), "vin": self.service.vin,
                "voltage": None, "demo": self.is_demo}})
        try:
            async for msg in ws:
                if msg.type != WSMsgType.TEXT:
                    continue
                try:
                    data = json.loads(msg.data)
                except Exception:
                    continue
                if data.get("type") == "live_stop":
                    await self.stop_polling()
                    continue
                handler = self.HANDLERS.get(data.get("type"))
                if handler:
                    try:
                        await getattr(self, handler)(data, ws)
                    except Exception as e:
                        await ws.send_json({"type": "error", "text": str(e)})
        finally:
            self.clients.discard(ws)
        return ws


def build_app() -> web.Application:
    srv = AppServer()
    app = web.Application()
    app["server"] = srv
    web_dir = _web_dir()

    async def index(_request):
        return web.FileResponse(os.path.join(web_dir, "index.html"))

    app.router.add_get("/", index)
    app.router.add_get("/ws", srv.ws_handler)
    app.router.add_static("/", web_dir, show_index=False)
    return app


def run(host: str = "127.0.0.1", port: int = 8723, open_browser: bool = True) -> None:
    app = build_app()

    async def _on_startup(_app):
        if open_browser:
            url = f"http://{host}:{port}/"
            try:
                webbrowser.open(url)
            except Exception:
                pass
            print(f"Yota Health is running. If your browser didn't open, go to: {url}")

    app.on_startup.append(_on_startup)
    web.run_app(app, host=host, port=port, print=None)
