"""Integration with a real headless Godot server: python3 tests/test_rooms.py."""
import asyncio
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile

import websockets

ROOT = Path(__file__).resolve().parents[1]
FLEET = (2, 2, 3, 4, 4, 7, 7, 8)


class Player:
    def __init__(self, connection):
        self.socket = connection
        self.session = None
        self.state = None

    @classmethod
    async def open(cls, uri):
        return cls(await websockets.connect(uri, close_timeout=1))

    async def request(self, action, **kwargs):
        await self.socket.send(json.dumps(dict(action=action, **kwargs)))

    async def receive(self, kind, after=-1):
        while True:
            msg = json.loads(await asyncio.wait_for(self.socket.recv(), 3))
            if msg["type"] == "session":
                self.session = msg
            if msg["type"] == "state":
                self.state = msg
                if kind == "state" and msg["rev"] >= after:
                    return msg
            elif msg["type"] == kind:
                return msg

    async def error(self, action, text, **kwargs):
        await self.request(action, **kwargs)
        assert text in (await self.receive("error"))["reason"]


async def sync(players, revision):
    states = await asyncio.gather(*(p.receive("state", revision) for p in players))
    for p, state in zip(players, states):
        hidden = state["game"]["teams"][1 - state["team"]]
        assert hidden["fleet"] == hidden["bonus"] == hidden["malus"] == {}
        assert all("token" not in peer for peer in state["players"])
        assert state["seat"] == p.session["seat"]
    assert len({state["rev"] for state in states}) == 1
    return states[0]["rev"]


async def action(players, actor, verb, **kwargs):
    revision = actor.state["rev"]
    await asyncio.sleep(0.065)
    await actor.request(verb, rev=revision, **kwargs)
    return await sync(players, revision + 1)


async def prepare(uri, mode):
    limit = 1 if mode == "1v1" else 2
    players = [await Player.open(uri) for _ in range(limit * 2)]
    host = players[0]
    await host.request("create", name="Hôte A", mode=mode, team="A")
    session = await host.receive("session")
    assert len(session["code"]) == 4 and len(session["token"]) == 48
    await sync([host], 0)
    await host.error("ready", "huit bateaux", rev=host.state["rev"])
    for i, p in enumerate(players[1:], 1):
        if i == 1:
            await p.error("join", "quatre caractères", name="B1", code=session["code"] + "ZZ", team="B")
            await p.error("join", "aucun salon", name="B1", code="IIII", team="B")
        await p.request("join", name=f'Joueur {i}', code=session["code"].lower(), team="A" if i % 2 == 0 else "B")
        await p.receive("session")
        await sync(players[:i + 1], i + 1)
    assert host.state["team_limit"] == limit
    assert host.state["full"]
    outsider = await Player.open(uri)
    try:
        await outsider.error("join", "complet", name="En trop", code=session["code"])
    finally:
        await outsider.socket.close()
    await host.error("place", "A1 à O20", rev=host.state["rev"], kind="fleet", index=0, cell="P1")
    await host.error("place", "A1 à O20", rev=host.state["rev"], kind="fleet", index=0, cell="A21")
    await host.error("place", "dépasse", rev=host.state["rev"], kind="fleet", index=7, cell="O20")
    for p in players[:2]:
        for row in range(1, len(FLEET) + 1):
            await action(players, p, "place", kind="fleet", index=row - 1, cell=f"A{row}")
        assert p.state["counts"][p.state["team"]]["fleet"] == 8
        await p.error("place", "occupée", rev=p.state["rev"], kind="fleet", index=1, cell="A1")
        for i in range(6):
            await action(players, p, "place", kind="bonus", index=i, cell=f"{chr(65+i)}10")
        for i in range(5):
            await action(players, p, "place", kind="malus", index=i, cell=f"{chr(65+i)}11")
        await action(players, p, "remove", kind="bonus", index=5)
        await action(players, p, "place", kind="bonus", index=5, cell="F10")
    for p in players[:-1]:
        await action(players, p, "ready")
        assert host.state["game"]["stage"] == "setup"
    await action(players, players[-1], "ready")
    assert host.state["game"]["stage"] == "play"
    assert all(p.state["self_ready"] for p in players)
    assert host.state["active"] == 0
    return players


async def test_duel(uri):
    players = await prepare(uri, "1v1")
    a, b = players
    try:
        await b.error("fire", "pas à toi", rev=b.state["rev"], cell="B3")
        await action(players, a, "fire", cell="B3")
        assert b.state["attack"]["cells"] == ["B3"] and a.state["attack"]["results"] == ["hit"]
        assert a.state["game"]["teams"][1]["shots"] == {"B3": "hit"}
        assert a.state["active"] == 1
        await a.error("fire", "pas à toi", rev=a.state["rev"], cell="A1")
        await action(players, b, "fire", cell="M13")
        assert a.state["attack"]["results"] == ["miss"]
        assert a.state["active"] == 0
        await action(players, a, "fire", cell="A1")
        await action(players, b, "fire", cell="L13")
        await action(players, a, "fire", cell="B1")
        assert a.state["attack"]["results"] == ["sunk"]
        assert a.state["active"] == 1
        await a.error("fire", "pas à toi", rev=a.state["rev"], cell="B3")
        await action(players, b, "fire", cell="K13")
        await a.error("fire", "déjà été visée", rev=a.state["rev"], cell="B3")
    finally:
        await asyncio.gather(*(p.socket.close() for p in players))
    print("1 contre 1 : code, placement, tir B3 touché, touché, coulé et eau donnent tous la main en face.", flush=True)


async def test_teams(uri):
    players = await prepare(uri, "2v2")
    a, b, c, d = players
    try:
        await c.error("fire", "pas à toi", rev=c.state["rev"], cell="B3")
        await action(players, a, "fire", cell="B3")
        assert all(p.state["attack"]["results"] == ["hit"] for p in players)
        assert a.state["active"] == 1
        await a.error("fire", "pas à toi", rev=a.state["rev"], cell="A1")
        await action(players, b, "fire", cell="L13")
        assert a.state["active"] == 2  # le second coéquipier d’A doit jouer
        await action(players, c, "fire", cell="C3")
        assert a.state["active"] == 3   # puis le second coéquipier de B
        await d.socket.close()
        for p in [a, b, c]:
            await p.receive("state")
            assert not p.state["full"]
        await b.error("fire", "en pause", rev=b.state["rev"], cell="L12")
        old = d.session
        resumed = await Player.open(uri)
        await resumed.request("resume", code=old["code"], token=old["token"])
        await resumed.receive("session")
        assert resumed.session["seat"] == old["seat"]
        players[3] = d = resumed
        await sync(players, a.state["rev"])
        assert a.state["full"]

        await action(players, d, "fire", cell="L12")
        targets = [f"{chr(65+c)}{i}" for i, length in enumerate(FLEET, 1) for c in range(length)]
        safe = iter(f"{col}{row}" for col in "HIJKL" for row in range(12, 21)
                    if f"{col}{row}" not in {"L12", "L13"})
        for cell in targets:
            if cell in a.state["game"]["teams"][1]["shots"]:
                continue
            if a.state["game"]["turn"] == 1:
                await action(players, players[a.state["active"]], "fire", cell=next(safe))
            assert a.state["game"]["turn"] == 0
            await action(players, players[a.state["active"]], "fire", cell=cell)
        assert a.state["game"]["stage"] == "finished"
        assert a.state["game"]["turn"] == 0 and d.state["counts"][1]["afloat"] == 0
    finally:
        await asyncio.gather(*(p.socket.close() for p in players))
    print("2 contre 2 : prêt automatique, rotation, flotte secrète, reconnexion et victoire.", flush=True)


async def test_effects(uri):
    players = await prepare(uri, "1v1")
    a, b = players
    safe = iter(f"{letter}{row}" for row in range(13, 21) for letter in "HIJKLMNOP" if letter != "P")
    async def give_a_turn():
        while a.state["game"]["turn"] == 1:
            await action(players, b, "fire", cell=next(safe))
    try:
        await action(players, a, "fire", cell="A10")
        assert a.state["active"] == 0
        await action(players, a, "resolve")
        assert a.state["active"] == 0
        await action(players, a, "fire", cell="B10")
        await action(players, a, "resolve", value="A2")
        assert "Case bonus révélée" in a.state["game"]["latest_hint"]
        assert b.state["game"]["latest_hint"] == ""
        await action(players, a, "fire", cell="C10")
        await action(players, a, "resolve", value="A1")
        assert "Sonar" in a.state["game"]["latest_hint"]
        await give_a_turn()
        await action(players, a, "fire", cell="D10")
        await action(players, a, "resolve")
        await give_a_turn()
        await action(players, a, "fire", cell="A11")
        assert not a.state["game"]["pending"]
        await give_a_turn()
        await action(players, a, "fire", cell="E10")
        await action(players, a, "resolve", value="L6")
        assert a.state["attack"]["cross"] and len(a.state["attack"]["cells"]) == 5
        await give_a_turn()
        await action(players, a, "fire", cell="D11")
        await action(players, a, "resolve", value="1")
        assert "ligne 1" in b.state["game"]["latest_hint"]
        assert "ligne 1" not in a.state["game"]["latest_hint"]
        await give_a_turn()
        await action(players, a, "fire", cell="E11")
        assert a.state["active"] == 1
        await a.error("resolve", "pas à toi", rev=a.state["rev"], value="A")
        await action(players, b, "resolve", value="A")
        await give_a_turn()
        await a.error("fire", "interdite", rev=a.state["rev"], cell="A20")
        await action(players, a, "fire", cell="B11")
        await action(players, a, "resolve")
        for _ in range(2):
            await action(players, b, "fire", cell=next(safe))
            assert a.state["game"]["turn"] == 1
        await give_a_turn()
        await action(players, a, "fire", cell="C11")
        await action(players, a, "resolve")
        await give_a_turn()
        await action(players, a, "fire", cell="F10")
        assert a.state["attack"]["results"] == ["surprise"]
        assert 0 <= a.state["game"]["pending"][0]["index"] < 5
    finally:
        await asyncio.gather(*(p.socket.close() for p in players))
    print("Bonus, malus, indices privés, tir en croix, zone interdite et surprise validés.", flush=True)


async def run(uri):
    await test_duel(uri)
    await test_teams(uri)
    await test_effects(uri)


if __name__ == "__main__":
    uri = os.environ.get("ROOM_TEST_URL")
    if uri:
        asyncio.run(run(uri))
    else:
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            port = probe.getsockname()[1]
        with tempfile.TemporaryDirectory() as work:
            for name in ("data", "cache", "config"):
                (Path(work) / name).mkdir()
            env = dict(os.environ, ROOM_PORT=str(port), ROOM_BIND="127.0.0.1",
                       XDG_DATA_HOME=work+"/data", XDG_CACHE_HOME=work+"/cache", XDG_CONFIG_HOME=work+"/config")
            server = subprocess.Popen(
                [os.getenv("GODOT", "godot"), "--headless", "--path", str(ROOT), "--script", "res://room_server.gd"],
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env)
            try:
                for line in server.stdout:
                    if line.startswith("Salons Bataille navale"):
                        break
                    if line.startswith(("ERROR:", "SCRIPT ERROR:")):
                        sys.stderr.write(line)
                else:
                    raise RuntimeError("Le serveur Godot n'a pas démarré.")
                asyncio.run(run(f"ws://127.0.0.1:{port}"))
            finally:
                server.terminate()
                log, _ = server.communicate(timeout=5)
                if log:
                    sys.stderr.write(log)
