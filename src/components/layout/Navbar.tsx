import {
  ChevronDown,
  LogOut,
  Menu,
  Moon,
  Settings,
  Sun,
  X,
} from "lucide-react";
import { Button } from "../ui/Button";
import { useEffect, useState } from "react";
import { useMenu } from "@/hooks/useMenu";
import { LevelBadge } from "@/components/ui/LevelBadge";
import { useTheme } from "@/contexts/ThemeContext";
import { Link, useLocation, useNavigate } from "react-router-dom";

export default function Navbar({
  displayName,
  signOut,
  onMenuToggle,
  sidebarOpen,
}: {
  displayName: string;
  signOut: () => void;
  onMenuToggle?: () => void;
  sidebarOpen?: boolean;
}) {
  const { theme, toggleTheme } = useTheme();
  const navigate = useNavigate();
  const accountMenu = useMenu();
  const isShowDropdown = accountMenu.isOpen;

  // The navbar stays mounted between pages (layout route), so close the
  // account menu whenever the page changes, e.g. after picking Settings
  const { pathname } = useLocation();
  const [shownPath, setShownPath] = useState(pathname);
  if (pathname !== shownPath) {
    setShownPath(pathname);
    accountMenu.close({ restoreFocus: false });
  }

  // Focus goes back to the menu button before navigating, so it isn't lost
  // when the menu unmounts
  const goTo = (path: string) => {
    accountMenu.close();
    navigate(path);
  };

  const [isLoggingOut, setIsLoggingOut] = useState(false);

  // The navbar stays mounted, so keep the shown time current: tick at the
  // start of each minute
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    let interval: ReturnType<typeof setInterval> | undefined;
    const msToNextMinute = 60_000 - (Date.now() % 60_000);
    const timeout = setTimeout(() => {
      setNow(new Date());
      interval = setInterval(() => setNow(new Date()), 60_000);
    }, msToNextMinute);
    return () => {
      clearTimeout(timeout);
      clearInterval(interval);
    };
  }, []);

  const currentDate = now.toLocaleDateString("en-US", {
    year: "numeric",
    month: "long",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  });

  const currentDay = now.toLocaleDateString("en-US", {
    weekday: "long",
  });

  const userInitials = displayName
    .split(" ")
    .slice(0, 2)
    .map((word) => word.charAt(0).toUpperCase())
    .join("");

  const handleLogout = () => {
    setIsLoggingOut(true);
    signOut();
  };

  return (
    <header className="bg-white border-b border-gray-300 dark:border-gray-700 z-50 dark:bg-gray-950 shrink-0">
      <div className="flex items-center justify-between">
        <button
          type="button"
          onClick={onMenuToggle}
          className="lg:hidden p-3 min-h-11 min-w-11 flex items-center justify-center hover:bg-gray-100 dark:hover:bg-gray-700 rounded-lg transition-colors ml-2"
          aria-label="Navigation menu"
          aria-expanded={!!sidebarOpen}
          aria-controls="app-sidebar"
        >
          {sidebarOpen ? (
            <X className="w-6 h-6 text-gray-700 dark:text-gray-300" />
          ) : (
            <Menu className="w-6 h-6 text-gray-700 dark:text-gray-300" />
          )}
        </button>

        <Link
          to="/dashboard"
          className="hidden lg:flex items-center gap-3 border-r border-gray-300 dark:border-gray-700 pr-4 md:pr-8 p-4 h-22 w-76 cursor-pointer"
        >
          <div className="w-10 h-10 flex items-center justify-center">
            {/* Decorative: the "HabitFlow" text next to it names the link */}
            <img src="/logo.png" alt="" />
          </div>
          {/* Not a heading: each page has its own <h1> */}
          <span
            className="font-display text-2xl font-bold text-gray-900 dark:text-gray-100 transition-colors duration-300 ease-in-out"
          >
            HabitFlow
          </span>
        </Link>

        <div className="flex lg:hidden items-center gap-2 p-2">
          <div className="w-8 h-8 flex items-center justify-center">
            <img src="/logo.png" alt="HabitFlow" />
          </div>
          <span
            className="font-display text-lg font-bold text-gray-900 dark:text-gray-100 transition-colors duration-300 ease-in-out"
          >
            HabitFlow
          </span>
        </div>

        <div className="flex-1 p-2 md:p-4">
          <div className="flex items-center justify-between">
            <div className="hidden md:block">
              {/* Decorative greeting, so a paragraph rather than a heading */}
              <p className="font-display font-bold text-gray-900 dark:text-gray-100 text-sm md:text-lg lg:text-3xl">
                Happy {currentDay}!
              </p>
              <p className="text-gray-600 dark:text-gray-400 text-sm">
                {currentDate}
              </p>
            </div>

            <div className="flex items-center gap-1 md:gap-2 relative ml-auto">
              <div className="hidden sm:block">
                <LevelBadge />
              </div>
              <button
                onClick={toggleTheme}
                className="p-2 min-h-11 min-w-11 flex items-center justify-center hover:bg-gray-100 dark:hover:bg-gray-700 rounded-lg transition-colors cursor-pointer"
                aria-label="Toggle theme"
              >
                {theme === "dark" ? (
                  <Moon className="w-5 h-5 text-gray-400" />
                ) : (
                  <Sun className="w-5 h-5 text-gray-600" />
                )}
              </button>
              <button
                type="button"
                className="hidden md:flex p-2 min-h-11 min-w-11 items-center justify-center hover:bg-gray-100 dark:hover:bg-gray-700 rounded-lg transition-colors cursor-pointer"
                onClick={() => navigate("/settings")}
                aria-label="Settings"
              >
                <Settings className="w-5 h-5 text-gray-600 dark:text-gray-400" />
              </button>
              <div {...accountMenu.wrapperProps} className="relative">
                <button
                  {...accountMenu.triggerProps}
                  type="button"
                  className={`flex items-center justify-between gap-1 md:gap-4 cursor-pointer p-2 rounded-full transition-colors ${
                    isShowDropdown
                      ? "bg-primary-100 dark:bg-gray-700"
                      : "hover:bg-primary-100 dark:hover:bg-gray-700/50"
                  }`}
                  aria-label={`Account menu for ${displayName}`}
                >
                  <span
                    className="bg-primary-500 rounded-full text-gray-800 p-2 font-bold text-sm md:text-base"
                    aria-hidden="true"
                  >
                    {userInitials}
                  </span>
                  <span className="hidden md:block text-gray-900 dark:text-gray-100">
                    {displayName}
                  </span>
                  <ChevronDown
                    className="w-4 h-4 md:w-5 md:h-5 text-gray-500 dark:text-gray-400"
                    aria-hidden="true"
                  />
                </button>

                {isShowDropdown && (
                  <div
                    {...accountMenu.menuProps}
                    className="flex flex-col items-start absolute right-0 top-14 mt-2 w-44 md:w-36 rounded-xl shadow-lg py-1 glass-card-no-border dark:bg-gray-800 dark:text-gray-100 p-1"
                  >
                    <Button
                      role="menuitem"
                      tabIndex={-1}
                      variant="ghost"
                      size="sm"
                      onClick={() => goTo("/settings")}
                    >
                      Profile
                    </Button>
                    <Button
                      role="menuitem"
                      tabIndex={-1}
                      variant="ghost"
                      size="sm"
                      onClick={() => goTo("/settings")}
                    >
                      Settings
                    </Button>
                    <div
                      role="separator"
                      className="border-t border-gray-200 dark:border-gray-700 my-2 w-full"
                    />
                    <Button
                      role="menuitem"
                      tabIndex={-1}
                      variant="ghost"
                      className="text-danger-500 dark:text-danger-400"
                      size="sm"
                      onClick={handleLogout}
                      isLoading={isLoggingOut}
                      leftIcon={<LogOut className="w-5 h-5" />}
                    >
                      Logout
                    </Button>
                  </div>
                )}
              </div>
            </div>
          </div>
        </div>
      </div>
    </header>
  );
}
