from typing import List, Optional
from pydantic import BaseModel
from enum import Enum
import time
import sys
import os
import logging
sys.path.append(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from utils.utils import DatabaseManager, generate_uuid

# Valid studio IDs for manual workshop population
VALID_MANUAL_STUDIOS = ["theroyaldancespace", "manifestbytmn", "beinrtribe", "goodmove_studios"]


class EventType(Enum):
    WORKSHOP = "workshop"
    INTENSIVE = "intensive"
    REGULARS = "regulars"

class ManualWorkshopEntry(BaseModel):
    by: str
    song: Optional[str]
    pricing_info: Optional[str]
    event_type: EventType
    day: int
    month: int
    year: int
    start_time: str ## "HH:MM AM/PM"
    end_time: str ## "HH:MM AM/PM"
    choreo_insta_link: Optional[str]
    artist_id_list: List[str]
    registration_link: Optional[str]
    registration_link_type: Optional[str]
    workshop_uuid: str
    is_archived: bool = False
    city: str = "bengaluru"

def manual_populate_workshops(studio_id: str, workshop_details: List[ManualWorkshopEntry], remove_existing_workshops: bool):
    if studio_id not in VALID_MANUAL_STUDIOS:
        logging.warning(f"Invalid studio_id: {studio_id}. Valid options: {VALID_MANUAL_STUDIOS}")
        return
    mongo_client = DatabaseManager.get_mongo_client("prod")
    workshop_updates = []
    for workshop in workshop_details:
        artist_id_list = workshop.artist_id_list
        song = workshop.song.lower() if workshop.song else None
        if song and artist_id_list and not workshop.choreo_insta_link:
            choreo_insta_link_entry = mongo_client["discovery"]["choreo_links"].find_one({"song": song, "artist_id_list": artist_id_list})
            if choreo_insta_link_entry:
                workshop.choreo_insta_link = choreo_insta_link_entry["choreo_insta_link"]

        doc = {
            "payment_link": workshop.registration_link,
            "payment_link_type": workshop.registration_link_type,
            "studio_id": studio_id,
            "city": workshop.city,
            "uuid": workshop.workshop_uuid,
            "event_type": workshop.event_type.value.lower(),
            "time_details": [
                {
                    "day": workshop.day,
                    "month": workshop.month,
                    "year": workshop.year,
                    "start_time": workshop.start_time,
                    "end_time": workshop.end_time
                }
            ],
            "by": workshop.by,
            "song": song,
            "pricing_info": workshop.pricing_info,
            "artist_id_list": artist_id_list,
            "updated_at":  time.time(),
            "version": 1,
            "choreo_insta_link": workshop.choreo_insta_link,
            "is_archived": workshop.is_archived,
        }
        workshop_updates.append(doc)
    collection = mongo_client["discovery"]["workshops_v2"]
    # Insert the new set first (tagged with this run's id), then delete the older documents,
    # so a crash in between never leaves the studio empty.
    run_id = generate_uuid()
    for doc in workshop_updates:
        doc["refresh_run_id"] = run_id
    if workshop_updates:
        try:
            insert_result = collection.insert_many(workshop_updates)
        except Exception:
            collection.delete_many({"studio_id": studio_id, "refresh_run_id": run_id})
            raise
        print(
            f"Inserted {len(insert_result.inserted_ids)} new workshops for {studio_id}"
        )
    else:
        print(f"No manual workshops to insert for {studio_id}")
    if remove_existing_workshops:
        delete_result = collection.delete_many({"studio_id": studio_id, "refresh_run_id": {"$ne": run_id}})
        print(
            f"Deleted {delete_result.deleted_count} existing workshops for {studio_id}"
        )

def main():

    ROYAL_DANCE_STUDIO_NUMBER = "7304733374"
    THANGAAT_GARBA_NUMBER = "7021211630"
    NATYA_SOCIAL_NUMBER = "9892652774"
    HIMANSHU_DULANI_NUMBER = "8296193112"
    RTRIBE_NUMBER = "7338003939"
    GOOD_MOVE_STUDIOS_NUMBER = "9826000000"
    AMULYA_NUMBER = "8197127284"

    manual_populate_workshops("theroyaldancespace", [
        # Amisha's workshop with time-based tiered pricing
        ManualWorkshopEntry(is_archived=True, by="Amisha Jayaram", song="o mama Tetema",
                            pricing_info="Early Bird (Till 19th Sept): ₹950/-\nStandard (20th-21st Sept): ₹950/-",
                            event_type=EventType.WORKSHOP, day=21, month=9, year=2025, start_time="03:00 PM",
                            end_time="05:00 PM", choreo_insta_link=None, registration_link="a", artist_id_list=["amisha_jayaram"],registration_link_type="nachna", workshop_uuid="theroyaldancespace_amisha_jayaram-workshop_21_9_2025_o_mama_tetema"),
        # Vivek & Aakanksha's workshops with time-based tiered pricing and bundle option
        ManualWorkshopEntry(is_archived=True, by="Vivek & Aakanksha", song="mayya mayya",
                            pricing_info="Early Bird (Till 18th Sept): ₹799/-\nStandard (19th-20th Sept): ₹999/-\nBUNDLE: Two Workshops Bundle Package: TWO_WORKSHOPS_BUNDLE: theroyaldancespace_vicky__pedia_aakanksha5678_workshop_20_9_2025_mayya,theroyaldancespace_vicky__pedia_aakanksha5678_workshop_20_9_2025_aavan: 1500: INR: Save ₹98 on both workshops (₹799 each = ₹1598 total)",
                            event_type=EventType.WORKSHOP, day=20, month=9, year=2025, start_time="04:00 PM",
                            end_time="06:00 PM", choreo_insta_link=None, registration_link="a", artist_id_list=["vicky__pedia","aakanksha5678"],registration_link_type="nachna", workshop_uuid="theroyaldancespace_vicky__pedia_aakanksha5678_workshop_20_9_2025_mayya"),
        ManualWorkshopEntry(is_archived=True, by="Vivek & Aakanksha", song="aavan jaavan",
                            pricing_info="Early Bird (Till 20th Sept): ₹999/-\nStandard (19th-20th Sept): ₹999/-\nBUNDLE: Two Workshops Bundle Package: TWO_WORKSHOPS_BUNDLE: theroyaldancespace_vicky__pedia_aakanksha5678_workshop_20_9_2025_mayya,theroyaldancespace_vicky__pedia_aakanksha5678_workshop_20_9_2025_aavan: 1500: INR: Save ₹98 on both workshops (₹799 each = ₹1598 total)",
                            event_type=EventType.WORKSHOP, day=20, month=9, year=2025, start_time="06:00 PM",
                            end_time="08:00 PM", choreo_insta_link=None, registration_link="a", artist_id_list=["vicky__pedia","aakanksha5678"],registration_link_type="nachna", workshop_uuid="theroyaldancespace_vicky__pedia_aakanksha5678_workshop_20_9_2025_aavan"),
        ############################
        
        ManualWorkshopEntry(is_archived=False, by="Ashish Dubey", song="Ucha Lamba Kad",
                            pricing_info="Early Bird (Till 26th Sept): ₹799/-\nStandard (27th-27th Sept): ₹999/-",
                            event_type=EventType.WORKSHOP, day=27, month=9, year=2025, start_time="06:00 PM",
                            end_time="08:00 PM", choreo_insta_link=None, registration_link="a", artist_id_list=["ashish.dubeyyyy"],registration_link_type="nachna", workshop_uuid="theroyaldancespace_aashish_dubeyy_workshop_27_9_2025_ucha_lamba_kad"),

    ], remove_existing_workshops = True)

    # beinrtribe and goodmove_studios are now populated automatically via
    # scripts/populate_workshops.py (--studio rtribe / --studio goodmove).


if __name__ == "__main__":
    main()