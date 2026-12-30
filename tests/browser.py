"""Browser tests for the local demo. Requires Playwright with Chromium."""
import os
import uuid
from pathlib import Path
from playwright.sync_api import sync_playwright, expect

URL = "http://127.0.0.1:" + os.getenv("PAYFLOW_PORT", "8080")


def capture(page, name):
    if folder := os.getenv("SCREENSHOTS"):
        Path(folder).mkdir(exist_ok=True)
        page.mouse.move(1, 1)
        page.evaluate("document.fonts.ready")
        page.screenshot(path=f"{folder}/{name}.png", full_page=True)


def button(page, name):
    return page.get_by_role("button", name=name, exact=True)


def demo(browser, device, width, height):
    page = browser.new_page(viewport={"width": width, "height": height}, locale="es-PE")
    errors = []
    page.on("pageerror", lambda exc: errors.append(str(exc)))
    page.set_default_timeout(6000)
    page.goto(URL)
    expect(button(page, "Entrar a la demo")).to_be_visible()
    capture(page, device + "-login")
    button(page, "Entrar a la demo").click()
    balance = page.get_by_test_id("balance")
    expect(balance).to_have_text("S/ 1,227.60")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    capture(page, device)
    button(page, "Ocultar saldo").click()
    expect(balance).not_to_contain_text("1,227")
    button(page, "Mostrar saldo").click()
    button(page, "Recibir").click()
    expect(page.locator("dialog code")).to_contain_text("@demo_")
    button(page, "Listo").click()
    button(page, "Diego").click()
    amount = page.get_by_label("Monto en soles")
    amount.fill("1234")
    button(page, "Revisar envío").click()
    expect(page.get_by_role("alert")).to_contain_text("insuficiente")
    amount.fill("27,60")
    page.get_by_label("Nota (opcional)").fill("Cena en Piura")
    button(page, "Revisar envío").click()
    expect(page.locator("dialog")).to_contain_text("Diego Ríos")
    capture(page, device + "-confirm")
    if device == "desktop":
        # Lose a response *after* the real server committed, then reload the tab.
        recorded = []

        def disconnect(route):
            response = route.fetch()
            assert response.status == 201
            recorded.append(response.json()["id"])
            route.abort()

        page.route("**/api/transfers", disconnect, times=1)
        button(page, "Confirmar envío").click()
        expect(button(page, "Reintentar envío")).to_be_visible()
        page.reload()
        button(page, "Reintentar envío").click()
        expect(page.locator("dialog code")).to_have_text(recorded[0])
    else:
        button(page, "Confirmar envío").click()
    expect(page.locator("dialog")).to_contain_text("Envío confirmado")
    expect(balance).to_have_text("S/ 1,200.00")
    button(page, "Listo").click()
    button(page, "Ver todos").click()
    expect(page.locator(".entry")).to_have_count(6)
    page.locator(".entry").first.click()
    expect(page.locator("dialog")).to_contain_text("Cena en Piura")
    button(page, "Listo").click()
    button(page, "Cerrar sesión").click()
    expect(button(page, "Iniciar sesión")).to_be_visible()
    assert not errors, errors
    page.close()
    print("OK", device, width, "x", height)


def registration(browser):
    page = browser.new_page()
    page.set_default_timeout(7000)
    page.goto(URL)
    button(page, "Crear una cuenta de prueba").click()
    handle = "test_" + uuid.uuid4().hex[:10]
    page.get_by_label("Nombre").fill("Ana Prueba")
    page.get_by_label("Alias").fill(handle)
    page.get_by_label("Contraseña").fill("Demo-password-2026")
    button(page, "Crear billetera").click()
    expect(page.get_by_test_id("balance")).to_have_text("S/ 1,000.00")
    button(page, "Cerrar sesión").click()
    page.get_by_label("Alias").fill(handle)
    page.get_by_label("Contraseña").fill("Demo-password-2026")
    button(page, "Iniciar sesión").click()
    expect(page.get_by_test_id("balance")).to_have_text("S/ 1,000.00")
    page.goto(URL + "/docs/")
    expect(page.locator(".swagger-ui .info")).to_contain_text("PayFlow")
    page.close()
    print("OK registration, login and Swagger UI")


if __name__ == "__main__":
    with sync_playwright() as playwright:
        chromium = playwright.chromium.launch(executable_path=os.getenv("CHROMIUM_PATH"))
        demo(chromium, "desktop", 1440, 960)
        demo(chromium, "mobile", 390, 844)
        registration(chromium)
        chromium.close()
