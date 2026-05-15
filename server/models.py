from sqlalchemy import Column, Integer, String, Text, ForeignKey, Float
from sqlalchemy.orm import relationship
from database import Base

class User(Base):
    __tablename__ = "users"

    id = Column(Integer, primary_key=True, index=True)
    username = Column(String, unique=True, index=True)
    hashed_password = Column(String)

    matrices = relationship("MatrixData", back_populates="owner")
    images = relationship("ImageRecord", back_populates="owner")

class MatrixData(Base):
    __tablename__ = "matrix_data"

    id = Column(Integer, primary_key=True, index=True)
    matrix_json = Column(Text)
    owner_id = Column(Integer, ForeignKey("users.id"))
    
    owner = relationship("User", back_populates="matrices")

class ImageRecord(Base):
    __tablename__ = "image_records"

    id = Column(Integer, primary_key=True, index=True)
    filename = Column(String)          # stored filename on server
    caption = Column(String, default="")
    description = Column(String, default="")
    bboxes_json = Column(Text, default="[]")  # JSON list of {coords, label}
    latitude = Column(Float, default=0.0)
    longitude = Column(Float, default=0.0)
    owner_id = Column(Integer, ForeignKey("users.id"))

    owner = relationship("User", back_populates="images")
