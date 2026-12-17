export function words(input) {
  return input.split(",").filter((word) => word !== "");
}
