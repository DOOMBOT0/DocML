# rag_server.py
from fastapi import FastAPI, HTTPException, UploadFile, File, Form
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
from ollama import Client
import chromadb
import json
import os
from langchain_text_splitters import RecursiveCharacterTextSplitter
from typing import List, Optional
import PyPDF2  # For PDF
from docx import Document  # For DOCX
from bs4 import BeautifulSoup  # For HTML

app = FastAPI()

# Enable CORS for Flutter desktop/web
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],  # Restrict in production
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Initialize services
ollama_client = Client(host="http://localhost:11434")
chroma_client = chromadb.PersistentClient(path="./chroma_db")
collection = chroma_client.get_or_create_collection(name="articles_demo")
text_splitter = RecursiveCharacterTextSplitter(
    chunk_size=200, chunk_overlap=20, separators=["."]
)

# Request/Response Models
class ChatRequest(BaseModel):
    query: str
    session_id: Optional[str] = "default"

class ChatResponse(BaseModel):
    answer: str
    sources: List[str]

class IngestRequest(BaseModel):
    text: str
    title: str
    doc_id: str

# Helper: Extract text from different file types
def extract_text_from_file(file_path: str, file_type: str) -> str:
    if file_type == "pdf":
        text = ""
        with open(file_path, "rb") as f:
            reader = PyPDF2.PdfReader(f)
            for page in reader.pages:
                text += page.extract_text() or ""
        return text
    elif file_type == "docx":
        doc = Document(file_path)
        return "\n".join([para.text for para in doc.paragraphs])
    elif file_type == "html":
        with open(file_path, "r", encoding="utf-8") as f:
            soup = BeautifulSoup(f.read(), "html.parser")
            return soup.get_text(separator="\n", strip=True)
    elif file_type == "txt":
        with open(file_path, "r", encoding="utf-8") as f:
            return f.read()
    else:
        raise ValueError(f"Unsupported file type: {file_type}")

# Endpoint: Ingest text/chunks into ChromaDB
@app.post("/ingest")
async def ingest_document(data: IngestRequest):
    try:
        sentences = text_splitter.split_text(data.text)
        for idx, chunk in enumerate(sentences):
            response = ollama_client.embed(
                model="nomic-embed-text",
                input=f"search_document: {chunk}"
            )
            embedding = response["embeddings"][0]

            collection.add(
                ids=[f"{data.doc_id}_chunk_{idx}"],
                embeddings=[embedding],
                documents=[chunk],
                metadatas=[{"title": data.title, "doc_id": data.doc_id}],
            )
        return {"status": "success", "chunks_ingested": len(sentences)}
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))

# Endpoint: Upload and process a file
@app.post("/ingest-file")
async def ingest_file(
    file: UploadFile = File(...),
    title: str = Form(...),
    doc_id: str = Form(...)
):
    try:
        # Save uploaded file temporarily
        file_path = f"./temp_{file.filename}"
        with open(file_path, "wb") as f:
            f.write(await file.read())

        # Extract text based on file type
        file_ext = file.filename.split(".")[-1].lower()
        text = extract_text_from_file(file_path, file_ext)

        # Clean up temp file
        os.remove(file_path)

        # Ingest the extracted text
        sentences = text_splitter.split_text(text)
        for idx, chunk in enumerate(sentences):
            response = ollama_client.embed(
                model="nomic-embed-text",
                input=f"search_document: {chunk}"
            )
            embedding = response["embeddings"][0]

            collection.add(
                ids=[f"{doc_id}_chunk_{idx}"],
                embeddings=[embedding],
                documents=[chunk],
                metadatas=[{"title": title, "doc_id": doc_id, "source": file.filename}],
            )

        return {"status": "success", "chunks_ingested": len(sentences)}
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))

# Endpoint: Chat with RAG
@app.post("/chat")
async def chat(request: ChatRequest):
    try:
        # Get embedding for the query
        query_embed = ollama_client.embed(
            model="nomic-embed-text",
            input=f"query: {request.query}"
        )["embeddings"][0]

        # Retrieve relevant chunks from ChromaDB
        results = collection.query(
            query_embeddings=[query_embed],
            n_results=5  # Retrieve top 5 chunks
        )

        # Build context from retrieved documents
        context = "\n\n".join(results['documents'][0]) if results['documents'][0] else ""
        sources = [
            meta.get("title", "Unknown") for meta in
            (results['metadatas'][0] if results['metadatas'] else [])
        ]

        # Build prompt for the LLM
        prompt = f"""You are a helpful document assistant. Answer the question based ONLY on the context provided.
If the context does not contain enough information to answer, say "I don't have enough information about that in the provided documents."

Context:
{context}

Question: {request.query}

Answer:"""

        # Generate response using Ollama
        response = ollama_client.generate(
            model="qwen2.5:7b-instruct-q4_K_M",
            prompt=prompt,
            options={"temperature": 0.1}
        )

        return ChatResponse(
            answer=response['response'],
            sources=list(set(sources))  # Unique sources
        )

    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))

# Health check endpoint
@app.get("/health")
async def health():
    return {"status": "ok", "service": "rag-api"}

if __name__ == "__main__":
    import uvicorn
    print("🚀 Starting RAG API Server on http://localhost:8000")
    uvicorn.run(app, host="0.0.0.0", port=8000)
