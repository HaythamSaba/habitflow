import React from "react";
import { Card } from "./Card";
import AnimatedNumber from "./AnimatedNumber";
import { Skeleton } from "./Skeleton";
import { cn } from "@/lib/utils";

export type StatCardTone = "primary" | "secondary" | "blue" | "purple";

/**
 * Icon chip colors per tone. Light-mode text shades are chosen for >=3:1
 * contrast against the chip's own light-mode background (checked by hand,
 * since these are decorative icons, not body text):
 * primary 3.3:1, secondary 4.6:1, blue 4.2:1, purple 4.6:1. Dark-mode chips
 * are translucent over the card surface; all four clear 8:1 there.
 */
const TONE_CHIP_CLASSES: Record<StatCardTone, string> = {
  primary:
    "bg-primary-100 text-primary-700 dark:bg-primary-900/40 dark:text-primary-300",
  secondary:
    "bg-secondary-100 text-secondary-800 dark:bg-secondary-900/40 dark:text-secondary-300",
  blue: "bg-blue-100 text-blue-600 dark:bg-blue-900/40 dark:text-blue-300",
  purple:
    "bg-purple-100 text-purple-600 dark:bg-purple-900/40 dark:text-purple-300",
};

type StatCardProps = {
  value: number | string;
  isPercentage?: boolean;
  title: string;
  description: string;
  /** Rendered inside the tone-colored chip; give it only size classes (e.g. "w-4 h-4") — the chip supplies its color via currentColor. */
  icon: React.ReactNode;
  tone: StatCardTone;
  showEmoji?: boolean;
  emoji?: string;
  /** Show a placeholder instead of the value (avoids a fake "0" while loading) */
  isLoading?: boolean;
};

export function StatCard({
  value,
  isPercentage = false,
  title,
  description,
  icon,
  tone,
  showEmoji = false,
  emoji,
  isLoading = false,
}: StatCardProps) {
  return (
    <Card
      className={cn(
        "flex-1 p-2.5 sm:p-4 lg:p-6",
        "shadow-primary-200 dark:shadow-primary-800 hover:shadow-xl hover:dark:shadow-xl transition-shadow duration-500",
      )}
    >
      <div className="flex items-center justify-between mb-2 lg:mb-4">
        <div
          className={cn(
            "size-9 lg:size-12 rounded-xl flex items-center justify-center",
            TONE_CHIP_CLASSES[tone],
          )}
        >
          {icon}
        </div>

        {isLoading ? (
          <Skeleton className="h-6 w-10 lg:h-8 lg:w-14 rounded-md" />
        ) : (
          <span className="font-display text-base sm:text-lg lg:text-2xl font-bold text-gray-900 dark:text-gray-100 flex items-center">
            {showEmoji && emoji && <span>{emoji}</span>}
            <AnimatedNumber value={value as number} />
            {isPercentage && "%"}
          </span>
        )}
      </div>

      <h3 className="text-xs lg:text-base font-medium text-gray-600 dark:text-gray-200 mb-1">
        {title}
      </h3>

      <p className="hidden sm:block text-xs text-gray-500 dark:text-gray-400">
        {description}
      </p>
    </Card>
  );
}
