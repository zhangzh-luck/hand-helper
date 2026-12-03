"""Preserve optional grade source fields without inventing historical values."""
from alembic import op
import sqlalchemy as sa

revision = "0019_grade_fidelity"
down_revision = "0018_life_mvp"
branch_labels = None
depends_on = None

FIELDS = {
    "original_term": 64, "retake_term": 64, "course_attribute": 255,
    "elective_category": 255, "planned_course": 64, "skill_score": 64,
    "midterm_score": 64, "validity": 64, "grade_label": 128,
    "cj0708id": 255, "jx0404id": 255,
}

def upgrade() -> None:
    for name, size in FIELDS.items():
        op.add_column("grades", sa.Column(name, sa.String(size), nullable=True))

def downgrade() -> None:
    # Downgrade discards the newly captured source fields; back up before using it.
    with op.batch_alter_table("grades") as batch:
        for name in reversed(FIELDS):
            batch.drop_column(name)
