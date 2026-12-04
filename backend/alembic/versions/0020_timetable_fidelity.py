"""Preserve timetable class, teacher metadata and unplaced notes."""
from alembic import op
import sqlalchemy as sa

revision = "0020_timetable_fidelity"
down_revision = "0019_grade_fidelity"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("courses", sa.Column("class_label", sa.String(255), nullable=True))
    op.add_column("courses", sa.Column("teaching_task_id", sa.String(255), nullable=True))
    op.add_column("courses", sa.Column("teacher_details", sa.Text(), nullable=True))
    op.create_table("timetable_notes", sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("term_id", sa.Integer(), sa.ForeignKey("academic_terms.id"), nullable=False),
        sa.Column("source_note_id", sa.String(128), nullable=False, unique=True),
        sa.Column("raw_text", sa.Text(), nullable=False),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.Column("updated_at", sa.DateTime(), nullable=False))
    op.create_index("ix_timetable_notes_term_id", "timetable_notes", ["term_id"])


def downgrade() -> None:
    op.drop_index("ix_timetable_notes_term_id", table_name="timetable_notes")
    op.drop_table("timetable_notes")
    with op.batch_alter_table("courses") as batch:
        batch.drop_column("teacher_details")
        batch.drop_column("teaching_task_id")
        batch.drop_column("class_label")
