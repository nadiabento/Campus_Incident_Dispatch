import threading
import time
from contextlib import asynccontextmanager

from fastapi import FastAPI
from sqlalchemy.exc import IntegrityError, ProgrammingError

from app.consumer import correr
from app.database import Base, engine
from app.routes import notifications


def criar_tabelas():
    # Com duas instâncias a arrancar ao mesmo tempo, as duas tentam criar
    # as tabelas. Se uma falhar porque a outra já as criou, tenta de novo.
    for tentativa in range(5):
        try:
            Base.metadata.create_all(bind=engine)
            return
        except (IntegrityError, ProgrammingError):
            print("Tabelas criadas por outra instância, a tentar de novo")
            time.sleep(1)
    # Última tentativa, para o erro aparecer se o problema for outro
    Base.metadata.create_all(bind=engine)


@asynccontextmanager
async def lifespan(app):
    # Cria as tabelas se não existirem
    criar_tabelas()
    # Arranca o consumidor numa thread própria
    threading.Thread(target=correr, daemon=True).start()
    yield


app = FastAPI(title="Serviço de Notificações", lifespan=lifespan)
app.include_router(notifications.router)


@app.get("/health")
def health():
    return {"status": "ok"}