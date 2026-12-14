import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import Icon from './Icon.jsx';
import useActiveHeading from '../../hooks/useActiveHeading.js';

export const flattenToc = (items) => items.flatMap((item) => [item, ...flattenToc(item.children)]);

// Whether the entry is the active heading or one of its sections holds it.
const holds = (item, slug) => item.slug === slug || item.children.some((child) => holds(child, slug));

export default function TableOfContents({ items }) {
	const flat = flattenToc(items);
	const active = useActiveHeading(flat.map((item) => item.slug));
	const listRef = useRef(null);
	const progressRef = useRef(null);
	const [marker, setMarker] = useState(null);

	useLayoutEffect(() => {
		if (!active) return;
		const find = () => listRef.current?.querySelector(`a[href="#${CSS.escape(active)}"]`);
		const place = () => {
			const link = find();
			if (!link) return;
			setMarker({
				top: link.offsetTop,
				left: link.offsetLeft,
				width: link.offsetWidth,
				height: link.offsetHeight,
			});
		};
		place();
		// Long lists run past the bottom of the screen, so scroll the active entry back into view.
		const link = find();
		const pane = link?.closest('.docs-toc-scroll');
		if (link && pane) {
			const rect = link.getBoundingClientRect();
			const paneRect = pane.getBoundingClientRect();
			if (rect.top < paneRect.top || rect.bottom > paneRect.bottom) {
				const behavior = matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth';
				pane.scrollBy({ top: rect.top - paneRect.top - paneRect.height / 3, behavior });
			}
		}
		// Groups sliding open or shut move the active entry, so keep the marker on it while the list resizes.
		const observer = new ResizeObserver(place);
		observer.observe(listRef.current.querySelector(':scope > ul'));
		return () => observer.disconnect();
	}, [active]);

	// The reading progress bar is written straight to the element so scrolling doesn't re-render the list.
	useEffect(() => {
		let frame = 0;
		const update = () => {
			frame = 0;
			const range = document.documentElement.scrollHeight - window.innerHeight;
			const progress = range > 0 ? Math.min(window.scrollY / range, 1) : 1;
			progressRef.current?.style.setProperty('transform', `scaleX(${progress})`);
		};
		const onScroll = () => {
			if (!frame) frame = requestAnimationFrame(update);
		};
		update();
		window.addEventListener('scroll', onScroll, { passive: true });
		window.addEventListener('resize', onScroll, { passive: true });
		return () => {
			cancelAnimationFrame(frame);
			window.removeEventListener('scroll', onScroll);
			window.removeEventListener('resize', onScroll);
		};
	}, []);

	// Mouse clicks glide to the section; keyboard and modified clicks keep the browser's own jump.
	const glide = (event) => {
		const link = event.target.closest('a[href^="#"]');
		const target = link && document.getElementById(link.hash.slice(1));
		if (!target || !event.detail || event.button || event.ctrlKey || event.metaKey || event.shiftKey) return;
		if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
		event.preventDefault();
		target.scrollIntoView({ behavior: 'smooth' });
		history.pushState(null, '', link.hash);
	};

	// Sub-sections only open under the section being read; closed ones stay mounted so they can slide shut.
	const renderList = (list) => (
		<ul>
			{list.map((item) => {
				const open = holds(item, active);
				return (
					<li key={item.slug}>
						<a
							href={`#${item.slug}`}
							className={`docs-toc-link docs-toc-depth-${item.depth}`}
							title={item.text}
							aria-current={item.slug === active ? 'true' : undefined}
						>
							{item.text}
						</a>
						{item.children.length > 0 && (
							<div className="docs-toc-group" data-open={open || undefined} inert={!open}>
								<div>{renderList(item.children)}</div>
							</div>
						)}
					</li>
				);
			})}
		</ul>
	);

	return (
		<nav className="docs-toc" aria-labelledby="docs-toc-heading" onClick={glide}>
			<h2 id="docs-toc-heading">On this page</h2>
			<div className="docs-toc-progress" aria-hidden="true">
				<span ref={progressRef} />
			</div>
			<div className="docs-toc-track" ref={listRef}>
				{marker && (
					<span
						className="docs-toc-marker"
						aria-hidden="true"
						style={{
							transform: `translate(${marker.left}px, ${marker.top}px)`,
							width: marker.width,
							height: marker.height,
						}}
					/>
				)}
				{renderList(items)}
			</div>
			<a href="#_top" className="docs-toc-top">
				<Icon name="up-arrow" />
				Back to top
			</a>
		</nav>
	);
}
