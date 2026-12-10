from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

from .routes import router
from .services import ConflictError, NotFoundError


app = FastAPI(
    title="Annotation Quality API",
    version="1.0.0",
    description=(
        "Tracks data-annotation tasks, submissions and reviews, and reports quality "
        "metrics (approval rate, rework rate, average score) per annotator and project."
    ),
)
app.include_router(router)


@app.get("/health", tags=["meta"])
def health():
    return {"status": "ok"}


@app.exception_handler(NotFoundError)
async def not_found_handler(_: Request, exc: NotFoundError):
    return JSONResponse(status_code=404, content={"detail": str(exc)})


@app.exception_handler(ConflictError)
async def conflict_handler(_: Request, exc: ConflictError):
    return JSONResponse(status_code=409, content={"detail": str(exc)})
