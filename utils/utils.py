"""Utility functions for the Dance Workshop application.

This module provides utility functions for database operations, date/time
formatting, URL handling, and screenshot capture functionality.
"""
import os
import re
import uuid
from collections import OrderedDict
from datetime import datetime
from io import BytesIO
from typing import Dict, Optional, Set, Tuple, Union
from urllib.parse import urljoin, urlparse
from pymongo.server_api import ServerApi
import requests
from bs4 import BeautifulSoup
from PIL import Image
from pymongo import MongoClient
from selenium import webdriver
from selenium.webdriver.chrome.service import Service
from selenium.webdriver.support.ui import WebDriverWait
from selenium.webdriver.support import expected_conditions as EC
from webdriver_manager.chrome import ChromeDriverManager
import asyncio
import functools
import inspect
import config
import time
import sys
import logging
from fastapi import FastAPI, Request
import threading
import queue

_CACHE_MISS = object()


class ResponseCache:
    """Bounded, thread-safe in-memory response cache.

    - At most `max_entries` entries; the least recently used entry is evicted first.
    - Entries older than their max age are treated as misses and evicted (on read, and
      opportunistically from the cold end on write).
    - `clear()` bumps `generation`; a result computed before a clear is not stored, so a
      response built from half-refreshed data (e.g. a studio mid-rewrite) isn't cached.
    """

    def __init__(self, max_entries: int = 2000):
        self._data: "OrderedDict[str, tuple]" = OrderedDict()  # key -> (stored_at, max_age, value)
        self._lock = threading.Lock()
        self._max_entries = max_entries
        self.generation = 0

    def get(self, key: str, max_age: float):
        now = time.time()
        with self._lock:
            entry = self._data.get(key)
            if entry is None:
                return _CACHE_MISS
            stored_at, _, value = entry
            if now - stored_at >= max_age:
                del self._data[key]
                return _CACHE_MISS
            self._data.move_to_end(key)
            return value

    def set(self, key: str, value, max_age: float, generation: int) -> bool:
        now = time.time()
        with self._lock:
            if generation != self.generation:
                return False  # cache was cleared while this value was being computed
            self._data[key] = (now, max_age, value)
            self._data.move_to_end(key)
            # Opportunistically drop expired entries from the least recently used end.
            for _ in range(10):
                if not self._data:
                    break
                old_key, (stored_at, old_max_age, _) = next(iter(self._data.items()))
                if old_key == key or now - stored_at < old_max_age:
                    break
                del self._data[old_key]
            while len(self._data) > self._max_entries:
                self._data.popitem(last=False)
            return True

    def clear(self) -> None:
        with self._lock:
            self._data.clear()
            self.generation += 1

    def __len__(self) -> int:
        with self._lock:
            return len(self._data)

    def __contains__(self, key) -> bool:
        with self._lock:
            return key in self._data


# Global variables for cache management
cache = ResponseCache(max_entries=2000)
_inflight_requests: Dict[Tuple[int, str], asyncio.Future] = {}
hot_reload_queue = queue.Queue()
hot_reload_lock = threading.Lock()
is_hot_reload_running = False

def generate_uuid():
    return str(uuid.uuid4())

def cache_response(expire: int = 3600):
    def decorator(func):
        @functools.wraps(func)
        async def wrapper(*args, **kwargs):
            # Create a cache key that works even if request isn't available
            request = kwargs.get("request")
            if request is not None and hasattr(request, "url"):
                cache_key = f"{func.__name__}-{request.url.path}-{request.query_params}"
            else:
                args_str = "-".join(str(arg) for arg in args)
                kwargs_str = "-".join(f"{k}:{v}" for k, v in kwargs.items())
                cache_key = f"{func.__name__}-{args_str}-{kwargs_str}"

            # Fast path: cache hit
            cached = cache.get(cache_key, expire)
            if cached is not _CACHE_MISS:
                return cached

            # Single-flight deduplication per event loop so concurrent cold misses query MongoDB once
            loop = asyncio.get_running_loop()
            flight_key = (id(loop), cache_key)
            existing_future = _inflight_requests.get(flight_key)
            if existing_future is not None and not existing_future.done():
                return await asyncio.shield(existing_future)

            future = loop.create_future()
            _inflight_requests[flight_key] = future
            generation = cache.generation
            try:
                response = await func(*args, **kwargs)
                cache.set(cache_key, response, expire, generation)
                if not future.done():
                    future.set_result(response)
                return response
            except BaseException as exc:
                if not future.done():
                    future.set_exception(exc)
                    # Avoid "Future exception was never retrieved" if no other waiter attached
                    future.exception()
                raise
            finally:
                if _inflight_requests.get(flight_key) is future:
                    del _inflight_requests[flight_key]

        return wrapper

    return decorator


def retry(max_attempts=3, backoff_factor=1, exceptions=(Exception,)):
    """
    Decorator that retries a function if specific exceptions are raised.

    :param max_attempts: Number of total attempts before giving up.
    :param backoff_factor: Initial delay between retries, which will be
                           multiplied by 2 after each failed attempt.
    :param exceptions: A tuple of exception types to catch and retry upon.
    """

    def decorator(func):
        @functools.wraps(func)
        def wrapper(*args, **kwargs):
            attempt = 0
            wait_time = backoff_factor

            while True:
                try:
                    return func(*args, **kwargs)
                except exceptions as e:
                    attempt += 1
                    if attempt >= max_attempts:
                        # Re-raise the last caught exception if we've hit the max attempts
                        raise
                    print(
                        f"Attempt {attempt} failed with {e!r}. "
                        f"Retrying in {wait_time} seconds..."
                    )
                    time.sleep(wait_time)
                    # Exponential backoff
                    wait_time *= 2

        return wrapper

    return decorator


# Constants
class ImageConfig:
    """Configuration for image handling."""

    MAGIC_API_KEY = os.environ.get("MAGIC_API_KEY", "cm6fgbo9y0001ib03xkjneiil")
    UPLOAD_ENDPOINT = "https://api.magicapi.dev/api/v1/magicapi/image-upload/upload"
    ALLOWED_MIME_TYPES = {"image/png", "image/jpeg", "image/gif"}
    MAX_FILE_SIZE = 10 * 1024 * 1024  # 10MB


class BrowserConfig:
    """Configuration for browser automation."""

    WINDOW_WIDTH = 1920
    WINDOW_HEIGHT = 1080
    PAGE_LOAD_TIMEOUT = 10
    SPA_CONTENT_TIMEOUT = 15  # Extra time for SPAs to render dynamic content
    DESKTOP_USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    CHROME_OPTIONS = [
        "--headless",
        "--no-sandbox",
        "--disable-dev-shm-usage",
        "--disable-gpu",
        "--disable-software-rasterizer",
        "--disable-web-security",
        "--disable-features=VizDisplayCompositor",
        "--force-device-scale-factor=1",
        "--hide-scrollbars",
    ]


class DatabaseConfig:
    """Configuration for database connections."""

    TIMEOUT_MS = 5000
    RETRY_WRITES = True
    W_CONCERN = "majority"


class DateTimeFormats:
    """Date and time format strings."""

    DATE_FORMAT = "%Y-%m-%d %H:%M:%S"
    READABLE_FORMAT = "%-d %b %Y %-I:%M%p"
    TIME_FORMAT = "%I:%M %p"


# Database Operations
class DatabaseManager:
    """Database connection and operation management."""

    # Class variable to store the singleton instance
    _instance = None
    _client = None
    _lock = threading.Lock()

    @classmethod
    def get_mongo_client(cls, env=config.DEFAULT_ENV) -> MongoClient:
        """Get a MongoDB client instance with connection pooling.

        This method implements a thread-safe singleton pattern to maintain
        a single MongoDB client with connection pooling across the application.

        Args:
            env (str, optional): Environment to use. Defaults to config.DEFAULT_ENV.
                If None, tries to parse from command-line arguments.

        Returns:
            MongoDB client configured with application settings and connection pooling

        Raises:
            Exception: If connection fails
        """
        # Return existing client if available
        if cls._client is not None:
            return cls._client

        # Thread-safe creation of new client
        with cls._lock:
            # Double-check lock pattern
            if cls._client is not None:
                return cls._client

            try:
                # If no environment specified, try to parse from command-line
                if env is None:
                    # Use the parse_args method from config to determine environment
                    cfg = config.parse_args(sys.argv[0] if len(sys.argv) > 0 else None)
                else:
                    # If environment is explicitly specified, create config for that env
                    cfg = config.Config(env)

                # Connection pool settings
                pool_options = {
                    "maxPoolSize": 100,  # Maximum number of connections in the pool
                    "minPoolSize": 10,  # Minimum number of connections in the pool
                    "maxIdleTimeMS": 30000,  # Maximum time a connection can remain idle (30 seconds)
                    "waitQueueTimeoutMS": 2000,  # How long a thread will wait for a connection (2 seconds)
                    "connectTimeoutMS": 10000,
                    # Fail fast (5s instead of pymongo's 30s default) when Atlas is unreachable
                    "serverSelectionTimeoutMS": 5000,
                    "retryWrites": DatabaseConfig.RETRY_WRITES,
                    "w": DatabaseConfig.W_CONCERN,
                }

                # Initialize MongoDB client with connection pooling
                client = MongoClient(
                    cfg.mongodb_uri, server_api=ServerApi("1"), **pool_options
                )
                try:
                    # Test the connection to verify it works
                    client.admin.command("ping")
                except Exception:
                    # Stop the client's background monitor threads before discarding it
                    client.close()
                    raise

                cls._client = client
                print("Successfully established MongoDB connection pool")
                return cls._client

            except Exception as e:
                cls._client = None  # Reset on failure
                raise Exception(f"Failed to connect to MongoDB: {str(e)}")

    @classmethod
    def close_connections(cls):
        """Close all connections in the MongoDB client pool."""
        if cls._client is not None:
            cls._client.close()
            cls._client = None
            print("MongoDB connection pool closed")


# Date and Time Operations
class DateTimeFormatter:
    """Date and time formatting utilities."""

    @staticmethod
    def convert_to_readable_format(timestamp: float) -> str:
        """Convert Unix timestamp to readable format with day suffix.

        Args:
            timestamp: Unix timestamp

        Returns:
            Formatted date string (e.g., "21st Mar 2024 2:30PM")
        """
        date_str = str(datetime.fromtimestamp(timestamp))
        dt = datetime.strptime(date_str, DateTimeFormats.DATE_FORMAT)
        readable_format = dt.strftime(DateTimeFormats.READABLE_FORMAT)

        day = dt.day
        if 4 <= day <= 20 or 24 <= day <= 30:
            suffix = "th"
        else:
            suffix = ["st", "nd", "rd"][day % 10 - 1]

        return f"{day}{suffix} {readable_format[2:]}"

    @staticmethod
    def get_formatted_date(time_details: Dict) -> str:
        """Format date using datetime module.

        Args:
            time_details: Dictionary with day, month, and year.

        Returns:
            Formatted date string (e.g., "07th Feb Thu").
        """
        date_obj = datetime(
            year=int(time_details["year"]),
            month=int(time_details["month"]),
            day=int(time_details["day"]),
        )

        day = date_obj.day
        suffix = (
            "th" if 11 <= day <= 13 else {1: "st", 2: "nd", 3: "rd"}.get(day % 10, "th")
        )

        return date_obj.strftime(f"%d{suffix} %b (%a)")

    @staticmethod
    def get_formatted_date_without_day(time_details: Dict) -> Optional[str]:
        """Format date using datetime module.

        Args:
            time_details: Dictionary with day, month, and year.

        Returns:
            Formatted date string (e.g., "07th Feb Thu").
        """
        if time_details["day"] is None:
            return None
        if time_details["month"] is None:
            return None
        if time_details["year"] is None:
            return None
        date_obj = datetime(
            year=int(time_details["year"]),
            month=int(time_details["month"]),
            day=int(time_details["day"]),
        )

        day = date_obj.day
        suffix = (
            "th" if 11 <= day <= 13 else {1: "st", 2: "nd", 3: "rd"}.get(day % 10, "th")
        )

        return date_obj.strftime(f"%d{suffix} %b")

    @staticmethod
    def get_formatted_date_with_day(time_details: Dict) -> str:
        """Format date using datetime module.

        Args:
            time_details: Dictionary with day, month, and year.

        Returns:
            Formatted date string (e.g., "07th Feb Thu").
        """
        date_obj = datetime(
            year=int(time_details["year"]),
            month=int(time_details["month"]),
            day=int(time_details["day"]),
        )

        day = date_obj.day
        suffix = (
            "th" if 11 <= day <= 13 else {1: "st", 2: "nd", 3: "rd"}.get(day % 10, "th")
        )

        return [date_obj.strftime(f"%d{suffix} %b (%a)"), date_obj.strftime(f"%A")]

    @staticmethod
    def get_formatted_time(time_details: Dict) -> str:
        """Format time range from time details dictionary.

        Args:
            time_details: Dictionary with start_time and end_time

        Returns:
            Formatted time range string (e.g., "6:00 PM - 7:30 PM")
        """
        start_time = time_details["start_time"]
        end_time = time_details["end_time"]
        if start_time is None or start_time == "":
            return "TBA"

        # Validate format before splitting
        if " " not in start_time:
            return "TBA"

        start_time, start_format = start_time.split(" ", 1)
        if ":" not in start_time:
            return "TBA"
        
        start_time_hour = start_time.split(":")[0].lstrip("0")
        start_time_minute = start_time.split(":")[1].lstrip("0")
        start_time_str = (
            f"{start_time_hour}:{start_time_minute}"
            if start_time_minute
            else start_time_hour
        )

        if end_time is None or end_time == "":
            return f"{start_time_str} {start_format}"

        # Validate end_time format before splitting
        if " " not in end_time:
            return f"{start_time_str} {start_format}"

        end_time, end_format = end_time.split(" ", 1)
        if ":" not in end_time:
            return f"{start_time_str} {start_format}"
        
        end_time_hour = end_time.split(":")[0].lstrip("0")
        end_time_minute = end_time.split(":")[1].lstrip("0")
        end_time_str = (
            f"{end_time_hour}:{end_time_minute}" if end_time_minute else end_time_hour
        )

        if start_format == end_format:
            return f"{start_time_str}-{end_time_str} {start_format}"
        else:
            return f"{start_time_str} {start_format} - {end_time_str} {end_format}"

    @staticmethod
    def get_timestamp_epoch(time_details: Dict) -> int:
        """Calculate Unix timestamp (epoch) from time details.

        Args:
            time_details: Dictionary with day, month, year, and start_time

        Returns:
            Unix timestamp (seconds since epoch)
        """
        # Extract date components
        year = int(time_details["year"])
        month = int(time_details["month"])
        day = int(time_details["day"])

        # Parse start_time or default to midnight (12:00 AM)
        start_time = time_details.get("start_time")
        if not start_time:
            hour, minute = 0, 0  # 12:00 AM as default
        else:
            try:
                # Normalize the time string first to handle variations
                time_str = start_time.strip()

                # Try to parse time in 12-hour format with or without leading zeros
                # Example formats: "1:00 PM", "01:00 PM", "11:00 AM"
                if "AM" in time_str or "PM" in time_str:
                    # Convert to standard format with leading zeros if needed
                    time_parts = (
                        time_str.replace("AM", "").replace("PM", "").strip().split(":")
                    )
                    if len(time_parts[0]) == 1:
                        # Add leading zero if hour is single digit
                        time_str = f"0{time_str}"

                    # Now parse with standard 12-hour format
                    time_obj = datetime.strptime(time_str, "%I:%M %p")
                    hour, minute = time_obj.hour, time_obj.minute
                # Try 24-hour format (e.g., "18:00")
                else:
                    time_obj = datetime.strptime(time_str, "%H:%M")
                    hour, minute = time_obj.hour, time_obj.minute
            except ValueError as e:
                print(
                    f"Warning: Could not parse time '{start_time}': {e}. Using midnight."
                )
                # If all parsing fails, default to midnight
                hour, minute = 0, 0

        # Create datetime object and convert to timestamp
        dt = datetime(year, month, day, hour, minute)
        return int(dt.timestamp())

    @staticmethod
    def get_current_timestamp() -> float:
        """Get current timestamp.

        Returns:
            Current Unix timestamp
        """
        return datetime.now().timestamp()


_chromedriver_path: Optional[str] = None
_chromedriver_lock = threading.Lock()


def _chromedriver_service() -> Service:
    """Chrome driver service; the driver path is resolved once per process (webdriver_manager
    otherwise checks versions, possibly over the network, on every call)."""
    global _chromedriver_path
    if _chromedriver_path is None:
        with _chromedriver_lock:
            if _chromedriver_path is None:
                _chromedriver_path = ChromeDriverManager().install()
    return Service(_chromedriver_path)


BROWSER_PAGE_LOAD_TIMEOUT_SECONDS = 45
BROWSER_SCRIPT_TIMEOUT_SECONDS = 30


# Screenshot and Image Operations
class ScreenshotManager:
    """Screenshot capture and management utilities."""

    @staticmethod
    def _wait_for_spa_content(driver, timeout: int = 15) -> None:
        """Wait for SPA (Single Page Application) content to fully render.

        This handles JavaScript frameworks (React, Vue, Angular) that render
        content dynamically after the initial page load.

        Args:
            driver: Selenium WebDriver instance
            timeout: Maximum time to wait in seconds
        """
        # JavaScript to check for common loading indicators
        loading_check_script = """
        return (function() {
            // Check for common loading indicator patterns
            var loadingIndicators = [
                // Common loading text patterns (case insensitive)
                document.body.innerText.toLowerCase().includes('loading...'),
                document.body.innerText.toLowerCase().includes('please wait'),

                // Common loading spinner classes/elements
                document.querySelector('.loading'),
                document.querySelector('.spinner'),
                document.querySelector('.loader'),
                document.querySelector('[class*="loading"]'),
                document.querySelector('[class*="spinner"]'),
                document.querySelector('[class*="skeleton"]'),

                // Common loading attributes
                document.querySelector('[aria-busy="true"]'),
                document.querySelector('[data-loading="true"]'),

                // Check for very short body content (likely still loading)
                document.body.innerText.trim().length < 100
            ];

            // Return true if ANY loading indicator is found
            for (var i = 0; i < loadingIndicators.length; i++) {
                if (loadingIndicators[i]) return true;
            }
            return false;
        })();
        """

        # Wait for loading indicators to disappear
        start_time = time.time()
        while time.time() - start_time < timeout:
            try:
                is_loading = driver.execute_script(loading_check_script)
                if not is_loading:
                    break
            except Exception:
                pass
            time.sleep(0.5)

        # Additional wait for page height to stabilize (content finished rendering)
        last_height = 0
        stable_count = 0
        while time.time() - start_time < timeout and stable_count < 3:
            try:
                current_height = driver.execute_script("return document.body.scrollHeight")
                if current_height == last_height:
                    stable_count += 1
                else:
                    stable_count = 0
                last_height = current_height
            except Exception:
                pass
            time.sleep(0.5)

    @staticmethod
    @retry(max_attempts=3, backoff_factor=2)
    def capture_screenshot(url: str, output_file: str) -> bool:
        """Capture full page screenshot of a URL in desktop view.

        Args:
            url: Website URL to capture
            output_file: Path to save the screenshot

        Returns:
            True when the screenshot was saved

        Raises:
            Exception: if the capture fails after the retries (so @retry can retry it and
                callers can report the error)
        """
        service = _chromedriver_service()
        chrome_options = webdriver.ChromeOptions()

        # Add basic Chrome options
        for option in BrowserConfig.CHROME_OPTIONS:
            chrome_options.add_argument(option)
        
        # Force desktop user agent
        chrome_options.add_argument(f"--user-agent={BrowserConfig.DESKTOP_USER_AGENT}")
        
        # Set initial window size to desktop dimensions
        chrome_options.add_argument(f"--window-size={BrowserConfig.WINDOW_WIDTH},{BrowserConfig.WINDOW_HEIGHT}")
        
        # Additional options to ensure desktop view
        chrome_options.add_argument("--force-device-scale-factor=1")
        chrome_options.add_argument("--disable-mobile-emulation")

        driver = webdriver.Chrome(service=service, options=chrome_options)

        try:
            # Bound page loads and scripts so a hung page can't stall the refresh
            driver.set_page_load_timeout(BROWSER_PAGE_LOAD_TIMEOUT_SECONDS)
            driver.set_script_timeout(BROWSER_SCRIPT_TIMEOUT_SECONDS)

            # Set desktop window size before loading page
            driver.set_window_size(BrowserConfig.WINDOW_WIDTH, BrowserConfig.WINDOW_HEIGHT)

            # Load the page
            driver.get(url)
            WebDriverWait(driver, BrowserConfig.PAGE_LOAD_TIMEOUT).until(
                lambda d: d.execute_script("return document.readyState") == "complete"
            )

            # Wait for SPA content to load (dynamic JavaScript rendering)
            # This handles React/Vue/Angular apps that load content after initial page load
            ScreenshotManager._wait_for_spa_content(driver, BrowserConfig.SPA_CONTENT_TIMEOUT)

            # Get page dimensions after loading
            total_width = driver.execute_script("return document.body.scrollWidth")
            total_height = driver.execute_script("return document.body.scrollHeight")

            # Ensure minimum desktop width for responsive sites
            final_width = max(total_width, BrowserConfig.WINDOW_WIDTH)
            final_height = max(total_height, BrowserConfig.WINDOW_HEIGHT)

            # Set final dimensions for full page capture
            driver.set_window_size(final_width, final_height)

            # Wait a moment for any responsive layout changes after resize
            time.sleep(1)

            if not driver.save_screenshot(output_file):
                raise RuntimeError(f"save_screenshot returned False for {url}")
            return True
        except Exception as e:
            print(f"Screenshot capture failed for {url}: {str(e)}")
            raise
        finally:
            try:
                driver.quit()
            except Exception:
                pass

    @staticmethod
    def upload_screenshot(screenshot_path: str) -> Dict:
        """Upload screenshot to image hosting service.

        Args:
            screenshot_path: Path to screenshot file

        Returns:
            Response JSON from upload service

        Raises:
            Exception: If upload fails
        """
        headers = {
            "accept": "application/json",
            "x-magicapi-key": ImageConfig.MAGIC_API_KEY,
        }

        try:
            with open(screenshot_path, "rb") as file:
                files = {"filename": (screenshot_path, file, "image/png")}
                response = requests.post(
                    ImageConfig.UPLOAD_ENDPOINT, headers=headers, files=files, timeout=30
                )
                response.raise_for_status()
                return response.json()
        except Exception as e:
            raise Exception(f"Screenshot upload failed: {str(e)}")


# URL Operations
class URLManager:
    """URL fetching and parsing utilities."""

    @staticmethod
    def fetch_url(url: str, timeout: int = 10) -> Tuple[str, Optional[str]]:
        """Fetch content from a URL.

        Args:
            url: URL to fetch
            timeout: Request timeout in seconds

        Returns:
            Tuple of (URL, content) where content may be None if fetch fails
        """
        try:
            # Add browser-like headers to avoid 403 Forbidden errors
            headers = {
                'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.124 Safari/537.36',
                'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8',
                'Accept-Language': 'en-US,en;q=0.5',
                'Accept-Encoding': 'gzip, deflate, br',
                'Connection': 'keep-alive',
                'Upgrade-Insecure-Requests': '1',
            }
            response = requests.get(url, headers=headers, timeout=timeout)
            response.raise_for_status()
            return url, response.text
        except requests.RequestException as e:
            print(f"URL fetch failed: {str(e)}")
            return url, None

    @staticmethod
    def fetch_url_with_selenium(
        url: str, timeout: int = 10, wait_for_regex: Optional[str] = None, wait_for_timeout: int = 30
    ) -> Tuple[str, Optional[str]]:
        """Fetch content from a JavaScript-rendered URL using Selenium.

        Args:
            url: URL to fetch
            timeout: Page load timeout in seconds
            wait_for_regex: If given, keep polling the rendered HTML until this regex matches
                (e.g. workshop links that a single-page app renders after an API call), up to
                wait_for_timeout seconds. Without it, the page is read 2 seconds after load.
            wait_for_timeout: Maximum seconds to wait for wait_for_regex

        Returns:
            Tuple of (URL, HTML content) where content may be None if fetch fails
        """
        service = _chromedriver_service()
        chrome_options = webdriver.ChromeOptions()

        # Add basic Chrome options
        for option in BrowserConfig.CHROME_OPTIONS:
            chrome_options.add_argument(option)

        # Force desktop user agent
        chrome_options.add_argument(f"--user-agent={BrowserConfig.DESKTOP_USER_AGENT}")

        # Set initial window size to desktop dimensions
        chrome_options.add_argument(f"--window-size={BrowserConfig.WINDOW_WIDTH},{BrowserConfig.WINDOW_HEIGHT}")

        # Additional options to ensure desktop view
        chrome_options.add_argument("--force-device-scale-factor=1")
        chrome_options.add_argument("--disable-mobile-emulation")

        driver = webdriver.Chrome(service=service, options=chrome_options)
        html_content = None

        try:
            # Bound page loads and scripts so a hung page can't stall the scrape
            driver.set_page_load_timeout(BROWSER_PAGE_LOAD_TIMEOUT_SECONDS)
            driver.set_script_timeout(BROWSER_SCRIPT_TIMEOUT_SECONDS)

            # Set desktop window size before loading page
            driver.set_window_size(BrowserConfig.WINDOW_WIDTH, BrowserConfig.WINDOW_HEIGHT)

            # Load the page
            driver.get(url)

            # Wait for page to load and JavaScript to execute
            WebDriverWait(driver, timeout).until(
                lambda d: d.execute_script("return document.readyState") == "complete"
            )

            # Additional wait for dynamic content (adjust as needed)
            time.sleep(2)

            # Get the rendered HTML content
            html_content = driver.page_source

            if wait_for_regex:
                deadline = time.time() + wait_for_timeout
                while not re.search(wait_for_regex, html_content) and time.time() < deadline:
                    time.sleep(1)
                    html_content = driver.page_source
                if not re.search(wait_for_regex, html_content):
                    print(f"Selenium: {url} rendered no match for {wait_for_regex!r} within {wait_for_timeout}s")

            return url, html_content

        except Exception as e:
            print(f"Selenium URL fetch failed for {url}: {str(e)}")
            return url, None
        finally:
            try:
                driver.quit()
            except Exception:
                pass

    @staticmethod
    def extract_links(html: str, base_url: str, domain: str) -> Set[str]:
        """Extract valid URLs from HTML content."""
        if not html or not base_url or not domain:
            return set()

        try:
            soup = BeautifulSoup(html, "html.parser")
            links = set()

            for a_tag in soup.find_all("a", href=True):
                try:
                    href = a_tag["href"].strip()

                    # Skip empty links, javascript, mailto, tel
                    if not href or href.startswith(
                        ("javascript:", "mailto:", "tel:", "#")
                    ):
                        continue

                    # Handle protocol-relative URLs (//example.com)
                    if href.startswith("//"):
                        href = f"https:{href}"

                    absolute_url = urljoin(base_url, href)
                    parsed_url = urlparse(absolute_url)

                    # Skip non-HTTP(S) protocols
                    if parsed_url.scheme not in ("http", "https"):
                        continue

                    # Normalize URL
                    normalized_url = parsed_url._replace(
                        fragment="",  # Remove fragments
                        params="",  # Remove params
                        query="",  # Remove query strings if needed
                    ).geturl()

                    if parsed_url.netloc == domain:
                        links.add(normalized_url)

                except Exception as e:
                    # Log error and continue with next link
                    continue

            return links

        except Exception as e:
            # Handle BeautifulSoup parsing errors
            return set()


# Image Utility Functions
def is_image_downloadable(url: Optional[str]) -> bool:
    """Check if an image URL is downloadable.

    Args:
        url: URL of the image to check

    Returns:
        Boolean indicating if the image is downloadable
    """
    if not url:
        return False

    try:
        # Send a HEAD request to check the image without downloading the full content
        response = requests.head(url, timeout=10, allow_redirects=True)

        # Check if the request was successful
        if response.status_code != 200:
            return False

        # Check content type to ensure it's an image
        content_type = response.headers.get("Content-Type", "").lower()
        if not content_type.startswith("image/"):
            return False

        # Optionally check content length if needed
        content_length = response.headers.get("Content-Length")
        if content_length and int(content_length) == 0:
            return False

        return True
    except Exception:
        return False


# Convenience functions
get_mongo_client = DatabaseManager.get_mongo_client
get_formatted_date = DateTimeFormatter.get_formatted_date
get_formatted_date_with_day = DateTimeFormatter.get_formatted_date_with_day
get_formatted_date_without_day = DateTimeFormatter.get_formatted_date_without_day
get_formatted_time = DateTimeFormatter.get_formatted_time
get_timestamp_epoch = DateTimeFormatter.get_timestamp_epoch
get_current_timestamp = DateTimeFormatter.get_current_timestamp
fetch_url = URLManager.fetch_url
fetch_url_with_selenium = URLManager.fetch_url_with_selenium
extract_links = URLManager.extract_links
capture_screenshot = ScreenshotManager.capture_screenshot
upload_screenshot = ScreenshotManager.upload_screenshot
is_image_downloadable = is_image_downloadable


# --- Change Stream Cache Invalidation ---
# Seconds of quiet (no change events) to wait before re-warming the cache after changes.
HOT_RELOAD_DEBOUNCE_SECONDS = 20


def _purge_cloudflare_cache(city_slugs) -> None:
    """Optionally purge Cloudflare edge cache for public catalog URLs after a DB change.

    Activates only when CLOUDFLARE_API_TOKEN and CLOUDFLARE_ZONE_ID are set in the environment.
    Uses a non-blocking file lock so multi-worker deployments only issue one purge per debounce.
    """
    token = os.environ.get("CLOUDFLARE_API_TOKEN", "").strip()
    zone_id = os.environ.get("CLOUDFLARE_ZONE_ID", "").strip()
    if not token or not zone_id:
        return

    import fcntl
    lock_fd = None
    try:
        lock_fd = os.open("/tmp/nachna-cf-purge.lock", os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return  # Another worker is already purging this burst

        base = os.environ.get("PUBLIC_SITE_URL", "https://nachna.com").rstrip("/")
        urls = [
            f"{base}/api/cities",
            f"{base}/api/workshops?version=v2",
            f"{base}/api/studios",
            f"{base}/api/artists",
            f"{base}/api/artists?has_workshops=true",
        ]
        for slug in city_slugs:
            urls.extend([
                f"{base}/api/discover?city={slug}",
                f"{base}/api/workshops?version=v2&city={slug}",
                f"{base}/api/studios?city={slug}",
                f"{base}/api/artists?has_workshops=true&city={slug}",
            ])

        headers = {
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
        }
        # Cloudflare Free allows up to 30 exact URLs per purge request
        for i in range(0, len(urls), 30):
            batch = urls[i:i + 30]
            resp = requests.post(
                f"https://api.cloudflare.com/client/v4/zones/{zone_id}/purge_cache",
                headers=headers,
                json={"files": batch},
                timeout=10,
            )
            if not resp.ok:
                print(f"Cloudflare cache purge failed ({resp.status_code}): {resp.text[:200]}")
        print(f"Cloudflare edge cache purged for {len(urls)} catalog URLs")
    except Exception as e:
        print(f"Cloudflare cache purge error (non-fatal): {e}")
    finally:
        if lock_fd is not None:
            try:
                fcntl.flock(lock_fd, fcntl.LOCK_UN)
                os.close(lock_fd)
            except OSError:
                pass


def start_cache_invalidation_watcher():
    import config
    import threading
    import requests

    # Use the connection pool instead of creating a new connection
    client = DatabaseManager.get_mongo_client()
    db = client["discovery"]

    async def _warm_local_worker_cache():
        """Warm THIS worker's in-memory cache directly so every Uvicorn worker stays hot."""
        from app.api.workshops import (
            get_cities,
            get_discover,
            get_workshops,
            get_studios,
            get_artists,
            _cached_active_city_slugs,
        )
        from app.database.images import invalidate_stored_image_ids

        invalidate_stored_image_ids()
        cities_resp = await get_cities()
        city_slugs = [c["slug"] for c in (cities_resp.get("cities") or []) if c.get("slug")]
        if not city_slugs:
            city_slugs = ["bengaluru"]

        # Refresh active slugs cache for /api/location/detect
        await asyncio.to_thread(_cached_active_city_slugs)

        # Warm global (no-city) endpoints for legacy iOS app clients + per-city endpoints
        tasks = [
            get_workshops(city=None),
            get_studios(city=None),
            get_artists(has_workshops=None, city=None),
            get_artists(has_workshops=True, city=None),
        ]
        for slug in city_slugs:
            tasks.extend([
                get_discover(city=slug),
                get_workshops(city=slug),
                get_studios(city=slug),
                get_artists(has_workshops=True, city=slug),
            ])
        results = await asyncio.gather(*tasks, return_exceptions=True)
        failures = [r for r in results if isinstance(r, Exception)]
        if failures:
            print(f"Local cache warmup finished with {len(failures)} error(s): {failures[0]}")
        else:
            print(f"Local worker cache warmed for cities={city_slugs} ({len(tasks) + 1} keys)")
        return city_slugs

    def process_hot_reload_queue():
        global is_hot_reload_running
        while True:
            try:
                # Wait for items in the queue
                trigger = hot_reload_queue.get()
                is_mutation = (trigger == "mutation")

                # Debounce: a refresh rewrites many documents in a burst, and each change
                # event queues a reload. Wait until no new event arrived for
                # HOT_RELOAD_DEBOUNCE_SECONDS, so the burst triggers one re-warm.
                while True:
                    try:
                        more = hot_reload_queue.get(timeout=HOT_RELOAD_DEBOUNCE_SECONDS)
                        if more == "mutation":
                            is_mutation = True
                    except queue.Empty:
                        break

                with hot_reload_lock:
                    is_hot_reload_running = True
                    try:
                        city_slugs = asyncio.run(_warm_local_worker_cache())
                        if is_mutation:
                            _purge_cloudflare_cache(city_slugs)
                        print("Cache hot reload completed")
                    except Exception as e:
                        print(f"Hot reload cache error: {e}")
                    finally:
                        is_hot_reload_running = False

            except Exception as e:
                print(f"Error in process_hot_reload_queue: {e}")
                is_hot_reload_running = False

    def watch_collection(collection):
        """Watch a collection forever: reconnect with exponential backoff (1s -> 60s) after
        any error, resuming from the last seen change. If the resume point is no longer
        available, start a fresh stream and drop the cache (changes may have been missed)."""
        from pymongo.errors import OperationFailure

        pipeline = [
            {
                "$match": {
                    "operationType": {"$in": ["insert", "update", "replace", "delete"]}
                }
            }
        ]
        resume_token = None
        backoff = 1
        while True:
            try:
                with collection.watch(
                    pipeline=pipeline, full_document="updateLookup", resume_after=resume_token
                ) as stream:
                    backoff = 1  # connected
                    for change in stream:
                        resume_token = stream.resume_token
                        print(
                            f"Change detected in {collection.name}: {change['operationType']}"
                        )
                        cache.clear()
                        # Add hot reload request to queue instead of starting immediately
                        hot_reload_queue.put("mutation")
            except OperationFailure as e:
                # ChangeStreamHistoryLost (286), or the resume token is otherwise unusable
                print(f"Change stream for {collection.name} failed ({e.code}): {e}; restarting without resume token")
                if resume_token is not None:
                    resume_token = None
                    cache.clear()
                    hot_reload_queue.put("mutation")
            except Exception as e:
                print(f"Change stream watcher error for {collection.name}: {e}; reconnecting in {backoff}s")
            time.sleep(backoff)
            backoff = min(backoff * 2, 60)

    def watch_changes():
        collections = ["studios", "artists_v2", "workshops_v2"]
        for coll_name in collections:
            coll = db[coll_name]
            threading.Thread(target=watch_collection, args=(coll,), daemon=True).start()

    # Start the queue processor thread
    threading.Thread(target=process_hot_reload_queue, daemon=True).start()

    # Start the change watcher threads
    threading.Thread(target=watch_changes, daemon=True).start()

    # Initial cache warmup (startup does not need to purge Cloudflare)
    hot_reload_queue.put("startup")
