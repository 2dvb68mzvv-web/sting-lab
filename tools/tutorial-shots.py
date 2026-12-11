"""Régénère les images du tutoriel (dossier tutorial/) à partir de l'appli.

Usage : python3 tools/tutorial-shots.py <dossier de l'appli> <dossier de sortie> [clé de stockage] [clé du tutoriel]
Crée des données d'exemple dans un navigateur neuf (programme, séance,
repas, pesées), puis capture les écrans clés en WebP (largeur 600 px).
Nécessite : playwright (chromium) et Pillow.
"""
import io, json, subprocess, sys, time, datetime as dt
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright

root, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
key = sys.argv[3] if len(sys.argv) > 3 else 'sting_lab_v1'
tuto_key = sys.argv[4] if len(sys.argv) > 4 else 'sting_lab_tutorial_seen_v1'
out.mkdir(parents=True, exist_ok=True)
PORT = '8991'
W, H = 390, 844

def save(png, name, top=0, height=560):
    img = Image.open(io.BytesIO(png))
    s = img.width / W
    img = img.crop((0, int(top * s), img.width, int(min(img.height, (top + height) * s))))
    img = img.resize((600, round(img.height * 600 / img.width)), Image.LANCZOS)
    img.save(out / f'{name}.webp', 'WEBP', quality=80, method=6)
    print('écrit', name, img.size)

srv = subprocess.Popen([sys.executable, '-m', 'http.server', PORT, '-d', str(root)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(1)
try:
    with sync_playwright() as p:
        b = p.chromium.launch()
        pg = b.new_page(viewport={'width': W, 'height': H}, device_scale_factor=2)
        pg.on('dialog', lambda d: d.accept())
        js = lambda code: pg.evaluate(code)
        close = lambda: js("document.querySelectorAll('dialog[open]:not(.tb-screen):not(.focus-screen)').forEach(d=>d.close())")
        def page(name):
            close(); js(f"document.querySelector('.tab-bar [data-page={name}]').click()"); pg.wait_for_timeout(350); js("window.scrollTo({top:0,behavior:'instant'})")
        def shot_el(selector, name, offset=-12, height=560):
            js(f"(()=>{{const e=document.querySelector('{selector}');window.scrollTo({{top:e.getBoundingClientRect().top+scrollY+({offset}),behavior:'instant'}})}})()"); pg.wait_for_timeout(250)
            save(pg.screenshot(), name, 0, height)

        pg.goto(f'http://localhost:{PORT}/index.html'); pg.wait_for_timeout(700)
        js(f"localStorage.setItem('{tuto_key}','1')")
        T = dt.date.today()
        body = []
        for k in range(42, -1, -1):
            if k % 3 == 1: continue
            w = round(78.4 - (42 - k) * 0.06 + (0.35 if k % 4 == 0 else -0.2 if k % 5 == 0 else 0), 1)
            body.append({'id': f'demo{k}', 'date': (T - dt.timedelta(days=k)).isoformat(), 'weight': w, 'waist': 86 if k == 42 else 84.5 if k == 0 else None, 'arm': None, 'chest': None, 'photo': ''})
        seed = {'body': body, 'food': [], 'training': [], 'habits': {}, 'goals': {'cal': 2200, 'pro': 150, 'carbs': 240, 'fat': 70, 'profile': {'height': 178}},
                'weightGoal': {'mode': 'loss', 'start': 78.4, 'target': 74, 'date': body[0]['date']}, 'weeklySeen': '9999-12-31'}
        js(f"localStorage.setItem('{key}',{json.dumps(json.dumps(seed))})"); pg.reload(); pg.wait_for_timeout(800); close()

        # Programme : création en 3 étapes.
        page('training'); js("document.querySelector('#newTemplate').click()"); pg.wait_for_timeout(400)
        for g in ('Pectoraux', 'Épaules', 'Triceps'): pg.click(f'[data-group="{g}"]')
        save(pg.screenshot(), 'programme-groupes', 0, 600)
        pg.click('.tb-foot [data-act=next]'); pg.wait_for_timeout(400)
        for i in (0, 3, 6): pg.locator('[data-act=pick]').nth(i).click()
        save(pg.screenshot(), 'programme-exercices', 40, 600)
        pg.click('.tb-foot [data-act=next]'); pg.wait_for_timeout(400); pg.fill('[data-name]', 'Push')
        save(pg.screenshot(), 'programme-reglages', 0, 600)
        pg.click('[data-act=save]'); pg.wait_for_timeout(500)

        # Lancer : choix du mode, focus, libre.
        page('training'); shot_el('#templateGrid', 'seance-lancer', -70, 420)
        js("document.querySelector('[data-open-workout]').click()"); pg.wait_for_timeout(500)
        save(pg.screenshot(), 'seance-mode', 120, 560)
        pg.click('[data-mode=focus]'); pg.wait_for_timeout(400)
        pg.fill('[data-fs-weight]', '60'); pg.fill('[data-fs-reps]', '10'); pg.click('[data-fs=done]'); pg.wait_for_timeout(2300)
        save(pg.screenshot(), 'seance-focus', 0, 640)
        pg.click('[data-fs=free]'); pg.wait_for_timeout(300)
        js("document.querySelector('.tab-bar [data-page=food]').click()"); pg.wait_for_timeout(500)
        save(pg.screenshot(), 'seance-libre', H - 380, 380)
        js("document.querySelector('#sessionBar').click()"); pg.wait_for_timeout(400)
        js("document.querySelector('#enterFocus, #workoutEditor .actions .btn.sm')?.click()"); pg.wait_for_timeout(300)
        js("document.querySelector('.fs-foot [data-fs=finish]')?.click()"); pg.wait_for_timeout(800); close()

        # Repas.
        page('food')
        pg.fill('#catalogSearch', 'poulet filet sans peau grille'); pg.wait_for_timeout(300); pg.locator('#foodMatches [data-pick]').first.click()
        pg.locator('.qty-chip', has_text='150 g').first.click()
        pg.fill('#catalogSearch', 'riz blanc cuit'); pg.wait_for_timeout(300)
        if pg.locator('#foodMatches [data-pick]').count(): pg.locator('#foodMatches [data-pick]').first.click()
        pg.fill('#catalogSearch', ''); js("document.querySelector('#catalogSearch').dispatchEvent(new Event('input',{bubbles:true}))")
        shot_el('#foodRemaining', 'repas-reste', -12, 480)
        shot_el('#mealIngredients', 'repas-composer', -150, 560)
        pg.click('#catalogSave'); pg.wait_for_timeout(2800)

        # Corps, Bilans, Accueil, Réglages.
        page('body'); save(pg.screenshot(), 'corps', 190, 600)
        pg.click('[data-body-range="3"]'); pg.wait_for_timeout(200); shot_el('#bodyRange', 'corps-courbe', -110, 520)
        page('stats'); save(pg.screenshot(), 'bilans', 0, 640)
        shot_el('#exportBtn', 'sauvegarde', -150, 330)
        page('home'); save(pg.screenshot(), 'accueil', 0, 640)
        close(); js("document.querySelector('#openLabSettings').click()"); pg.wait_for_timeout(400); js("window.scrollTo({top:0,behavior:'instant'})")
        shot_el('#labTheme', 'reglages', -120, 520)
finally:
    srv.terminate()
